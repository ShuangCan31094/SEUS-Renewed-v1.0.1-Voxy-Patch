/*
================================================================================
 Voxy LOD patch -- OPAQUE pass
 Target pack : SEUS Renewed v1.0.1
================================================================================
 Voxy appends this file to its own fragment shader (quads.frag compiled with
 PATCHED_SHADER defined) and calls voxy_emitFragment() once for every visible
 LOD fragment that survived Voxy's own depth / alpha-cutout tests.

 Goal: reproduce the g-buffer that SEUS Renewed's "gbuffers_terrain.fsh" writes,
 so that every deferred pass of the pack (shadow map lookup, deferred lighting,
 volumetric light, fog, SSAO, DoF, TAA) keeps working on LOD pixels exactly as
 it does on vanilla terrain.

 SEUS Renewed layouts                       terrain : DRAWBUFFERS:0123
                                            water   : DRAWBUFFERS:02345
   colortex0 = albedo.rgba
   colortex1 = (torchLight, skyLight, emissive, parallaxShadow)
   colortex2 = (encodedNormal.xy, blockLight, albedo.a)     [terrain]
   colortex2 = (encodedNormal.xy, 0, tex.a)                 [water]
   colortex3 = (smoothness, metallic, (materialID+0.1)/255, albedo.a)   [terrain]
   colortex3 = (curvedTorch, rawSky, materialID/255, tex.a*5)           [water]
   colortex4 = (encodedWaterNormal.xy, 0, 1)                == gaux1   [water]

 Buffer formats, from the pack's own declarations in composite2.fsh:71-78:
 colortex0 RGB8, colortex1 RGBA8, colortex2 RGB16, colortex3 RGB8, colortex4
 RGBA16. gbuffers_terrain is NOT a transparent-geometry program, so this pass -
 unlike voxy_translucent.glsl - writes with blending off, which is also what the
 pack does.

--------------------------------------------------------------------------------
 WHY THIS FILE ALSO KNOWS ABOUT WATER
--------------------------------------------------------------------------------
 Voxy decides opaque vs translucent per BLOCK MODEL, through a flag baked into
 the model data: lod/block_model.glsl

     bool modelIsTranslucent(BlockModel model) { return ((model.flagsA)&4u) != 0; }

 so a fluid normally lands in the translucent list and is drawn by
 voxy_translucent.glsl. That is not guaranteed for every block that can hold a
 fluid (and it changes between Voxy versions), so this pass keeps a water
 fallback that writes the *same* g-buffer the pack's water stage writes. If a
 fluid were drawn here as ordinary terrain it would silently lose its material id
 and its gaux1 normal, and SEUS would skip the whole water branch - which shows
 up in game as a flat, matte, uniformly grey-blue sheet.

 The fallback costs one extra draw buffer (colortex4, declared in voxy.json as
 "opaqueDrawBuffers": [0, 1, 2, 3, 4]); for ordinary terrain that buffer is
 simply filled with (0,0,0,1), which nobody reads.

 Note this pass does NOT assume an unassigned block id means water - most
 opaque LOD blocks really are terrain, and doing so would flood the scene. Only
 the explicit fluid / ice ids are honoured here.

 Restrictions imposed by Voxy (see its wiki "Notes & Limitations"):
   * dFdx/dFdy and implicit-derivative texture sampling are undefined, because
     Voxy discards helper invocations before our code runs. The wave fetch is
     therefore pinned to an explicit mip.
   * uniforms / samplers / ssbos must NOT be declared here, Voxy injects them.
   * layout(location = k) lands on colortex number drawBuffers[k].
================================================================================
*/

/* ---------------------------------------------------------------- outputs --
 * indices correspond to "opaqueDrawBuffers": [0, 1, 2, 3, 4]
 */
layout(location = 0) out vec4 voxyColortex0;   /* albedo                      */
layout(location = 1) out vec4 voxyColortex1;   /* lightmap / emissive         */
layout(location = 2) out vec4 voxyColortex2;   /* normal + block light        */
layout(location = 3) out vec4 voxyColortex3;   /* smoothness / metallic / mat */
layout(location = 4) out vec4 voxyColortex4;   /* water normal == gaux1       */
layout(location = 5) out vec4 voxyColortex8;   /* v36: LOD marker (r=1 on LOD) */

/* ------------------------------------------------------------ tunables ----- */
#define VOXY_LOD_MATERIAL_ID   1.0   /* 1.0 == SEUS' generic terrain material  */
#define VOXY_LOD_SMOOTHNESS    0.0   /* resource pack specular is not readable */
#define VOXY_LOD_METALLIC      0.0   /* for the LOD atlas, so stay fully rough */
#define VOXY_LOD_EMISSIVE      0.0   /* SEUS writes emissive = 0 for terrain   */

/* --- water fallback (only used when a fluid reaches this pass) ------------- */
#define VOXY_LOD_MAT_ID_WATER  6.0   /* composite2.fsh:430                     */
#define VOXY_LOD_MAT_ID_ICE    8.0   /* composite2.fsh:432                     */

/* The pack's own wave constants (both figures are gbuffers_water.fsh's). */
#define VOXY_LOD_WAVE_HEIGHT       0.75
#define VOXY_LOD_SAMPLE_DISTANCE   13.0
#define VOXY_LOD_ANIM_SPEED        1.0
#define VOXY_LOD_WATER_PARALLAX    1   /* match pack WATER_PARALLAX (gbuffers_water.fsh:26) */

/* Same WaterFog bridge as voxy_translucent.glsl - read the header there. The
 * column is written into colortex2.b and picked up by the marked hook at the top
 * of WaterFog() in composite2.fsh, and by the VOXY_LOD_WATERREFRACT_BRIDGE in
 * composite3.fsh. Keep these five values identical in both patch files.
 * VOXY_LOD_MAX_COLUMN = ln(100) / 0.20 (the pack's own WaterFog fogDensity):
 * the column at which the pack's own water fog reaches 1% visibility. */
#define VOXY_LOD_SEA_DEPTH         14.0
#define VOXY_LOD_MAX_COLUMN        23.0
#define VOXY_LOD_MIN_SIN           0.02
#define VOXY_LOD_COLUMN_SCALE     128.0

/* Set to 1 to replace the water fallback with a colour code (same encoding as
 * voxy_translucent.glsl; the blue channel reads 0.25 here). Leave at 0. */
#define VOXY_LOD_DEBUG 0

/* ============================================================ shared water ==
 * The wave generator, ported verbatim from the pack. It has to exist in both
 * patch files because Voxy pastes each one into quads.frag separately; the two
 * copies are injected from a single source by water_block.py and are compared
 * byte for byte by checkpatch.py, so they cannot drift apart.
 * ========================================================================= */
/* >>> VOXY_SHARED_WATER_BEGIN >>> */

/* ---------------------------------------------------------------- helpers --
 * Ported verbatim from SEUS Renewed's own water shader. The comments cite the
 * original pack, gbuffers_water.fsh (":N") and gbuffers_water.vsh (":N").
 */

vec2 voxyEncodeNormal(vec3 n) {                      /* Common.inc:16 */
    float p = sqrt(n.z * 8.0 + 8.0);
    return n.xy / p + 0.5;
}

float voxyCurveBlockLightTorch(float blockLight) {   /* :306-314 */
    float falloff = 10.0;
    blockLight = exp(-(1.0 - blockLight) * falloff);
    return max(0.0, blockLight - exp(-falloff));
}

float voxyAlmostIdentity(float x, float m, float n) {   /* :156-165 */
    if (x > m) return x;
    float a = 2.0 * n - m;
    float b = 2.0 * m - 3.0 * n;
    float t = x / m;
    return (a * t + b) * t * t + n;
}

/* :127-148. The pack calls texture2D() here, which needs implicit derivatives;
 * Voxy discards helper invocations before this code runs, so derivatives are
 * undefined.  Pinning mip 0 explicitly changes nothing about the result, because
 * textureSmooth() already does its own bilinear blend by hand and the pack never
 * declares noisetexMipmapEnabled. */
vec4 voxyTextureSmooth(sampler2D tex, vec2 coord) {
    vec2 res = vec2(64.0, 64.0);

    coord *= res;
    coord += 0.5;

    vec2 whole = floor(coord);
    vec2 part  = fract(coord);

    part.x = part.x * part.x * (3.0 - 2.0 * part.x);
    part.y = part.y * part.y * (3.0 - 2.0 * part.y);

    coord = whole + part;

    coord -= 0.5;
    coord /= res;

    return textureLod(tex, coord, 0.0);
}

/* :167-224, verbatim.  `isIce` replaces the pack's isice varying and `time` is
 * FRAME_TIME = frameTimeCounter * ANIMATION_SPEED (gbuffers_water.fsh:84).
 * Six octaves of voxyTextureSmooth, weights 1 / 4.1 / 17.25 / 15.25 / 29.25 /
 * 15.25, exactly as the pack stacks them. */
float voxyGetWaves(vec3 position, float scale, float isIce, float time) {
    float speed = 0.9;
    speed = mix(speed, 0.0, isIce);

    vec2 p = position.xz / 20.0;
    p.xy -= position.y / 20.0;
    p.x = -p.x;
    p.x += (time / 40.0) * speed;
    p.y -= (time / 40.0) * speed;

    float weight = 1.0;
    float weights = weight;
    float allwaves = 0.0;

    float wave = voxyTextureSmooth(noisetex, (p * vec2(2.0, 1.2)) + vec2(0.0,  p.x * 2.1)).x;
    p /= 2.1;  p.y -= (time / 20.0) * speed; p.x -= (time / 30.0) * speed;
    allwaves += wave;

    weight = 4.1; weights += weight;
    wave = voxyTextureSmooth(noisetex, (p * vec2(2.0, 1.4)) + vec2(0.0, -p.x * 2.1)).x;
    p /= 1.5;  p.x += (time / 20.0) * speed;
    wave *= weight;
    allwaves += wave;

    weight = 17.25; weights += weight;
    wave = voxyTextureSmooth(noisetex, (p * vec2(1.0, 0.75)) + vec2(0.0,  p.x * 1.1)).x;
    p /= 1.5;  p.x -= (time / 55.0) * speed;
    wave *= weight;
    allwaves += wave;

    weight = 15.25; weights += weight;
    wave = voxyTextureSmooth(noisetex, (p * vec2(1.0, 0.75)) + vec2(0.0, -p.x * 1.7)).x;
    p /= 1.9;  p.x += (time / 155.0) * speed;
    wave *= weight;
    allwaves += wave;

    weight = 29.25; weights += weight;
    wave = abs(voxyTextureSmooth(noisetex, (p * vec2(1.0, 0.8)) + vec2(0.0, -p.x * 1.7)).x * 2.0 - 1.0);
    p /= 2.0;  p.x += (time / 155.0) * speed;
    wave = 1.0 - voxyAlmostIdentity(wave, 0.2, 0.1);
    wave *= weight;
    allwaves += wave;

    weight = 15.25; weights += weight;
    wave = abs(voxyTextureSmooth(noisetex, (p * vec2(1.0, 0.8)) + vec2(0.0,  p.x * 1.7)).x * 2.0 - 1.0);
    wave = 1.0 - voxyAlmostIdentity(wave, 0.2, 0.1);
    wave *= weight;
    allwaves += wave;

    allwaves /= weights;
    return allwaves;
}

/* :226-254.  The pack computes distAngleWeight and then immediately overwrites
 * it with 1.0 (:237-238), so the varying `distance` it would have needed is
 * never read, and is not reproduced here. */
vec3 voxyGetWaterParallaxCoord(vec3 position, vec3 viewVector, float isIce, float time) {
    vec3 parallaxCoord = position.xyz;

    vec3 stepSize = vec3(0.6 * VOXY_LOD_WAVE_HEIGHT, 0.6 * VOXY_LOD_WAVE_HEIGHT, 0.6);

    float waveHeight = voxyGetWaves(position, 1.0, isIce, time);

    vec3 pCoord = vec3(0.0, 0.0, 1.0);

    vec3 step = viewVector * stepSize;
    float distAngleWeight = 1.0;
    step *= distAngleWeight;

    float sampleHeight = waveHeight;

    for (int i = 0; sampleHeight < pCoord.z && i < 120; ++i) {
        pCoord.xy = mix(pCoord.xy, pCoord.xy + step.xy,
                        clamp((pCoord.z - sampleHeight) /
                              (stepSize.z * 0.2 * distAngleWeight / (-viewVector.z + 0.05)),
                              0.0, 1.0));
        pCoord.z += step.z;
        sampleHeight = voxyGetWaves(position + vec3(pCoord.x, 0.0, pCoord.y), 1.0, isIce, time);
    }

    parallaxCoord = position.xyz + vec3(pCoord.x, 0.0, pCoord.y);
    return parallaxCoord;
}

/* :256-303, verbatim.  `viewSpacePos` replaces "gl_ModelViewMatrix * vertexPos"
 * (the fragment position in view space) and `position` is the ABSOLUTE world
 * position, exactly like the pack's worldPosition varying.  Returns a normal in
 * TANGENT space, as the pack does.  The slope constant is the pack's own
 * 20 * WAVE_HEIGHT / sampleDistance = 20 * 0.75 / 13. */
vec3 voxyGetWavesNormal(vec3 position, float scale, mat3 tbnMatrix, vec3 viewSpacePos,
                        float isIce, float time) {
    vec3 viewVector = normalize(tbnMatrix * viewSpacePos);
    viewVector = normalize(viewVector);

#if VOXY_LOD_WATER_PARALLAX
    position = voxyGetWaterParallaxCoord(position, viewVector, isIce, time);
#endif

    const float sampleDistance = VOXY_LOD_SAMPLE_DISTANCE;

    position -= vec3(0.005, 0.0, 0.005) * sampleDistance;

    float wavesCenter = voxyGetWaves(position, scale, isIce, time);
    float wavesLeft   = voxyGetWaves(position + vec3(0.01 * sampleDistance, 0.0, 0.0), scale, isIce, time);
    float wavesUp     = voxyGetWaves(position + vec3(0.0, 0.0, 0.01 * sampleDistance), scale, isIce, time);

    vec3 wavesNormal;
    wavesNormal.r = wavesCenter - wavesLeft;
    wavesNormal.g = wavesCenter - wavesUp;

    wavesNormal.r *= 20.0 * VOXY_LOD_WAVE_HEIGHT / sampleDistance;
    wavesNormal.g *= 20.0 * VOXY_LOD_WAVE_HEIGHT / sampleDistance;

    wavesNormal.b = 1.0;
    wavesNormal.rgb = normalize(wavesNormal.rgb);

    return wavesNormal.rgb;
}

/* Voxy's face index follows Minecraft's Direction order:
 *   0 DOWN  1 UP  2 NORTH  3 SOUTH  4 WEST  5 EAST     axis = face >> 1
 * (quads.frag already flips it with gl_FrontFacing before handing it over) */
vec3 voxyFaceNormal(uint face) {
    float s = ((face & 1u) == 0u) ? -1.0 : 1.0;
    uint  axis = face >> 1u;
    if (axis == 0u) return vec3(0.0, s, 0.0);
    if (axis == 1u) return vec3(0.0, 0.0, s);
    return vec3(s, 0.0, 0.0);
}

/* TBN, built exactly the way gbuffers_water.vsh:129-160 builds it.  tangent and
 * binormal are the pack's per-face axes, given in world space by the vsh, taken
 * to view space here; `normalView` is the already camera-facing view space
 * normal.  The layout is the pack's own
 *   mat3(tangent.x, binormal.x, normal.x, tangent.y, ..., tangent.z, ...)
 * which makes "v * tbn" evaluate to "v.x*tangent + v.y*binormal + v.z*normal",
 * i.e. the tangent space -> view space transform the pack relies on. */
mat3 voxyBuildTbn(vec3 faceNormalWorld, vec3 normalView, mat3 toView) {
    vec3 tangentW;
    vec3 binormalW;

    if (abs(faceNormalWorld.x) > 0.5) {
        tangentW  = vec3(0.0, 0.0, faceNormalWorld.x > 0.0 ? -1.0 : 1.0);
        binormalW = vec3(0.0, -1.0, 0.0);
    } else if (abs(faceNormalWorld.y) > 0.5) {
        tangentW  = vec3(1.0, 0.0, 0.0);
        binormalW = vec3(0.0, 0.0, 1.0);
    } else {
        tangentW  = vec3(faceNormalWorld.z > 0.0 ? 1.0 : -1.0, 0.0, 0.0);
        binormalW = vec3(0.0, -1.0, 0.0);
    }

    vec3 tangentV  = normalize(toView * tangentW);
    vec3 binormalV = normalize(toView * binormalW);

    return mat3(tangentV.x, binormalV.x, normalView.x,
                tangentV.y, binormalV.y, normalView.y,
                tangentV.z, binormalV.z, normalView.z);
}

/* Block ids.  SEUS Renewed ships no block.properties, so Iris falls back to the
 * pre-1.13 numerical table: water = 8/9, ice = 79, stained glass = 95/160. */
bool voxyIsWaterId(int id) { return id == 8 || id == 9; }
bool voxyIsIceId(int id)   { return id == 79; }

/* <<< VOXY_SHARED_WATER_END <<< */

/* --------------------------------------------- cross-plant up-normal ------
 * Vanilla / SEUS' near-field gbuffers_terrain shade cross-shaped plants
 * (grass, flowers, saplings, vines, tall plants, wheat) with an UP normal, so
 * skylight reaches all their crossed quads evenly.  Voxy bakes those plants
 * as ordinary 6-face boxes; the face-decoded normal is a horizontal side
 * normal, which leaves their sides about one shade darker than near-field
 * grass.  Restore the up normal for those block ids to close the gap.
 *
 * Ids are this pack's own mc_Entity.x values (pre-1.13 numerical table, no
 * block.properties in this pack - same table as water 8/9 and ice 79), taken
 * verbatim from gbuffers_terrain.vsh:228-267:
 *   6 sapling, 31 tall grass, 32 dead bush, 37 flower, 38 rose,
 *   59 wheat, 106 vine, 175 tall (double) plant,
 *   1920/1921/1925 Biomes O' Plenty thorns/sunflower/medium grass.
 * Leaves (18/161) are deliberately NOT included: they are box geometry with
 * SSS and must keep their face normal.
 *
 * Set VOXY_CROSS_PLANT_UP_NORMAL to 0 to restore the original face normals.
 */
#define VOXY_CROSS_PLANT_UP_NORMAL 1

/* Fallback ID diagnostic (0 = off). Set to 1 to repaint LOD blocks by id:
 * RED=id<=0 (unmapped/renamed plants), GREEN=6, BLUE=37/38, YELLOW=59/175,
 * MAGENTA=18/161, WHITE=8/9, GREY=79, OLIVE=other.  Used to confirm short
 * grass is in the unmapped bucket; leave at 0 for normal rendering. */
#define VOXY_LOD_DEBUG_ID 0

#if VOXY_CROSS_PLANT_UP_NORMAL
bool voxyIsCrossPlantId(int id) {
    /* id <= 0 is deliberately treated as a cross plant.  Iris' pre-1.13 legacy
     * table has no entry for modern names such as short_grass / tall_grass
     * (renamed after 1.13), so Voxy reports them as -1 (or 0 on some builds).
     * ID-diagnostic on v3 confirmed: leaves 18/161 and flowers 37/38 showed up,
     * but 31 never did - short grass fell into the unmapped bucket.  Terrain
     * blocks keep positive legacy ids, so this only catches renamed plants. */
    return id <= 0   || id == 6    || id == 31   || id == 32   ||
           id == 37   || id == 38   || id == 59   || id == 106  ||
           id == 175  || id == 1920 || id == 1921 || id == 1925;
}
#endif

/* ------------------------------------------- side normal (v11-side) ------
 * Voxy bakes each block model's original quad shade/AO bit:
 *     modelIsShaded(model) == ((model.flagsA) & 8u) != 0    (block_model.glsl)
 * This is the SAME shade bit vanilla uses: true for solid block faces, false
 * for cross plants / non-shaded models.  Querying it keeps the true geometric
 * face normal on the SIDE faces of every solid block.  The v3 id guess cannot:
 * Iris' pre-1.13 table maps ALL 1.13+ blocks (deepslate, blackstone, copper,
 * mud, ...) to customId <= 0, which v3 read as "renamed plant" -> those blocks'
 * side normals became UP and their side lighting/reflection was lost.
 *
 * VOXY_LOD_SIDE_NORMAL = 0 falls back to the exact v10 behaviour.
 */
#define VOXY_LOD_SIDE_NORMAL 1
#if VOXY_LOD_SIDE_NORMAL
bool voxyIsCrossPlantModel(uint modelId) {
    return !modelIsShaded(modelData[modelId]);
}
#endif

/* --- v12: cutout (leaves) side normal + material id -------------------------
 * SEUS marks leaves with materialID 3 (gbuffers_terrain.vsh:268; oak=18 and
 * others=161 in the pre-1.13 table this pack uses - the v3 ID-diagnostic on
 * this very pack confirmed 18/161 are reported).  composite2.fsh:2086 then
 * forces sunlight = 0.5 for mask.leaves and composite.fsh:493 runs the SSS
 * NdotL=0.5 path, so backlit crowns stay lit.  LOD leaves were mislabelled
 * materialID 1, so none of that ran and the crown became a black silhouette.
 * Restore ID 3, and force the true geometric face normal on EVERY leaf face
 * (vertical sides included) even if Voxy tagged the model shade=false.
 * VOXY_LOD_CUTOUT_SIDE_NORMAL = 0 restores the v11-side behaviour. */
#define VOXY_LOD_CUTOUT_SIDE_NORMAL 1
#define VOXY_LOD_MAT_ID_LEAF 3.0     /* composite2.fsh:427 leaf material */
#define VOXY_LOD_MAT_ID_PLANT 2.0    /* composite2.fsh:426 grass/flower/crop material (v18) */
#if VOXY_LOD_CUTOUT_SIDE_NORMAL
bool voxyIsLeafId(int id) { return id == 18 || id == 161 || id == 1609 || id == 1901; }   // v122 UNION: 161 = pre-1.13 (SEUS has no block.properties); 1609/1901 = HGES modern
#endif

/* ------------------------------------------------------------- main hook --- */

/* gbuffers_water.fsh:84 hard-codes FRAME_TIME = frameTimeCounter * ANIMATION_SPEED. */
#define VOXY_FRAME_TIME (frameTimeCounter * VOXY_LOD_ANIM_SPEED)

void voxy_emitFragment(VoxyFragmentParameters parameters) {

    /* v36: mark this fragment as Voxy LOD (original chunks leave colortex8=0) */
    voxyColortex8 = vec4(1.0, 0.0, 0.0, 1.0);

    /* ------------------------------------------------------ lightmap ------
     * parameters.lightMap is a 0..1 uv into Minecraft's 16x16 lightmap,
     * x = block light, y = sky light. gbuffers_terrain.vsh:199-200 scales the
     * block channel with 33.05 and the sky channel with 33.75.
     */
    vec2 blockLight;
    blockLight.x = clamp((parameters.lightMap.x * 33.05 / 32.0) - 1.05 / 32.0, 0.0, 1.0);
    blockLight.y = clamp((parameters.lightMap.y * 33.75 / 32.0) - 1.05 / 32.0, 0.0, 1.0);

    /* The water stage scales BOTH channels with 33.05 (gbuffers_water.fsh:490-491). */
    vec2 waterLight;
    waterLight.x = clamp((parameters.lightMap.x * 33.05 / 32.0) - 1.05 / 32.0, 0.0, 1.0);
    waterLight.y = clamp((parameters.lightMap.y * 33.05 / 32.0) - 1.05 / 32.0, 0.0, 1.0);

    /* -------------------------------------------------------- albedo ------
     * sampledColour is the baked block texture (already mip filtered and
     * alpha-cutout tested by Voxy). tinting carries the biome / block colour
     * tint, i.e. it replaces vanilla's gl_Color.
     */
    vec4 albedo = parameters.sampledColour * parameters.tinting;
    albedo.a = parameters.sampledColour.a;

    int blockId = int(parameters.customId);
    bool isWater = voxyIsWaterId(blockId);
    bool isIce   = voxyIsIceId(blockId);
#if VOXY_LOD_CUTOUT_SIDE_NORMAL
    bool isLeaf = voxyIsLeafId(blockId);
#else
    bool isLeaf = false;
#endif

    /* ------------------------------------------- positions (from depth) ----
     * Needed for the camera facing correction and for the world space ripples.
     * worldRaw is in whatever frame Voxy's vxViewProj uses; the pack's
     * worldPosition is absolute, so rebuild it when Voxy renders relative.
     */
    vec2 ndcXY = gl_FragCoord.xy / vec2(max(viewWidth, 1.0), max(viewHeight, 1.0)) * 2.0 - 1.0;
    vec4 worldRaw4 = vxViewProjInv * vec4(ndcXY, gl_FragCoord.z * 2.0 - 1.0, 1.0);

    vec3 worldRaw = vec3(0.0);
    vec3 viewPos  = vec3(0.0);
    if (abs(worldRaw4.w) > 1e-6) {
        worldRaw = worldRaw4.xyz / worldRaw4.w;
        viewPos  = mat3(vxModelView) * worldRaw + vxModelView[3].xyz;
    }

    vec3 cameraWorld = vxModelViewInv[3].xyz;
    vec3 worldPos = (dot(cameraWorld, cameraWorld) < 1.0) ? worldRaw + cameraPosition
                                                          : worldRaw;

    vec3 dirWorld = normalize(mat3(vxModelViewInv) * normalize(viewPos));

    float sinDepression = max(-dirWorld.y, VOXY_LOD_MIN_SIN);
    float waterColumn = min(VOXY_LOD_SEA_DEPTH / sinDepression, VOXY_LOD_MAX_COLUMN);
    float columnEncoded = clamp(waterColumn / VOXY_LOD_COLUMN_SCALE, 0.0, 1.0);

    /* ------------------------------------------------------- normal -------
     * Resource pack normal maps cannot be used here, the LOD atlas is laid out
     * differently from the vanilla block atlas, so the geometric face normal is
     * used instead. The camera facing correction is applied to the FACE normal,
     * before the TBN is built - see voxy_translucent.glsl for why.
     */
    vec3 faceNormalWorld = voxyFaceNormal(parameters.face);

#if VOXY_LOD_SIDE_NORMAL
    /* Side normal: decide from Voxy's own shade flag.  Solid blocks (including
     * every 1.13+ block that customId cannot name) keep their TRUE geometric
     * face normal on ALL faces, vertical sides included; only non-shaded
     * models (cross plants) get the vanilla UP normal.  The camera-facing flip
     * below still applies to solids - it repairs Voxy's inward box side faces. */
    bool isCrossPlant = voxyIsCrossPlantModel(parameters.modelId);
    // v122: keep the TRUE geometric face normal on LOD plants (HGES parity).
    // Flattening to UP erased all side-face 3D relief. isCrossPlant stays
    // TRUE so the material-ID path below still writes matID 2 (mask.grass).
    // if (isCrossPlant) faceNormalWorld = vec3(0.0, 1.0, 0.0);
#elif VOXY_CROSS_PLANT_UP_NORMAL
    /* legacy v3 id guess: VOXY_LOD_SIDE_NORMAL 0 restores v10 exactly */
    bool isCrossPlant = voxyIsCrossPlantId(blockId);
    if (isCrossPlant) faceNormalWorld = vec3(0.0, 1.0, 0.0);
#else
    bool isCrossPlant = false;
#endif

#if VOXY_LOD_CUTOUT_SIDE_NORMAL
    /* Leaves are cube geometry with AO: keep the real geometric normal on all
     * faces, sides included.  Never let a stray shade=false tag turn them into
     * an UP normal - that is exactly what erases the side faces. */
    if (isLeaf) {
        isCrossPlant = false;
        faceNormalWorld = voxyFaceNormal(parameters.face);
    }
#endif

    vec3 faceNormalView  = normalize(mat3(vxModelView) * faceNormalWorld);
    // v122: plants now carry real side normals, so repair their inward
    // box faces too (the !isCrossPlant guard was only valid with UP normals).
    if (dot(faceNormalView, viewPos) > 0.0) faceNormalView = -faceNormalView;

    vec2 normalEnc = voxyEncodeNormal(faceNormalView);

    /* --------------------------------------------- lightmap curve ---------
     * SEUS' directional "torchLambert" term needs dFdx/dFdy, which are not
     * available here, so it is omitted (safe: SEUS only uses it to fade torch
     * light, and LOD blocks far away are lit almost exclusively by the sun).
     */
    vec2 mcLightmap = blockLight;
    mcLightmap.x = voxyCurveBlockLightTorch(mcLightmap.x);
    mcLightmap.x = pow(mcLightmap.x, 0.25);

    /* -------------------------------------------------------- water -------
     * Only reached when Voxy baked a fluid as SOLID. Writes exactly what
     * gbuffers_water.fsh writes (colortex1 included, because in THIS pass we
     * are the only writer at this pixel; the pack's water stage skips colortex1
     * because gbuffers_terrain already filled it for the block behind).
     */
    if (isWater || isIce) {
        float materialId = isWater ? VOXY_LOD_MAT_ID_WATER : VOXY_LOD_MAT_ID_ICE;

        if (isWater && (parameters.face >> 1u) == 0u) {
            mat3 tbn = voxyBuildTbn(faceNormalWorld, faceNormalView, mat3(vxModelView));
            vec3 wavesNormal = voxyGetWavesNormal(worldPos, 1.0, tbn, viewPos,
                                                  0.0, VOXY_FRAME_TIME);
            normalEnc = voxyEncodeNormal(normalize(wavesNormal * tbn));
        }

        float waterTorch = pow(voxyCurveBlockLightTorch(waterLight.x), 0.25);

#if VOXY_LOD_DEBUG
        /* R = 0.5 + customId*0.05, G = classified as water, B = 0.25 (this pass) */
        voxyColortex0 = vec4(clamp(0.5 + float(blockId) * 0.05, 0.0, 1.0),
                             isWater ? 1.0 : 0.0, 0.25, 1.0);
        voxyColortex1 = vec4(0.0, 1.0, 0.0, 1.0);
        voxyColortex2 = vec4(0.5, 0.5, 0.0, columnEncoded);
        voxyColortex3 = vec4(waterTorch, waterLight.y, (1.0 + 0.1) / 255.0, 1.0);
        voxyColortex4 = vec4(0.5, 0.5, 0.0, 1.0);
        return;
#endif

        voxyColortex0 = vec4(0.0, 0.0, 0.0, 0.2);                    /* :483/:547 */
        voxyColortex1 = vec4(waterTorch, waterLight.y, 0.0, 1.0);
        voxyColortex2 = vec4(normalEnc, columnEncoded, 0.2);         /* :549      */
        voxyColortex3 = vec4(waterTorch, waterLight.y, (materialId + 0.1) / 255.0, 1.0);
        voxyColortex4 = vec4(normalEnc, 0.0, 1.0);                   /* :565      */
        return;
    }

    /* -------------------------------------------------------- terrain ----- */
#if VOXY_LOD_DEBUG_ID
    if (blockId <= 0)                          voxyColortex0 = vec4(1.00,0.00,0.00,1.0);
    else if (blockId == 6)                     voxyColortex0 = vec4(0.00,1.00,0.00,1.0);
    else if (blockId == 37 || blockId == 38)   voxyColortex0 = vec4(0.00,0.00,1.00,1.0);
    else if (blockId == 59 || blockId == 175)  voxyColortex0 = vec4(1.00,1.00,0.00,1.0);
    else if (blockId == 18 || blockId == 161)  voxyColortex0 = vec4(1.00,0.00,1.00,1.0);
    else if (blockId == 8 || blockId == 9)     voxyColortex0 = vec4(1.00,1.00,1.00,1.0);
    else if (blockId == 79)                    voxyColortex0 = vec4(0.50,0.50,0.50,1.0);
    else                                       voxyColortex0 = vec4(0.35,0.35,0.00,1.0);
#else
    voxyColortex0 = albedo;
#endif
    voxyColortex1 = vec4(mcLightmap.xy, VOXY_LOD_EMISSIVE, 1.0);
    voxyColortex2 = vec4(normalEnc.xy, blockLight.x, albedo.a);
    /* v18: LOD cross plants (grass/flowers/crops baked by Voxy) share the real
     * plants' material path - vanilla contact march, plant strength, up normal. */
    float terrainMatId = isLeaf ? VOXY_LOD_MAT_ID_LEAF
                        : (isCrossPlant ? VOXY_LOD_MAT_ID_PLANT : VOXY_LOD_MATERIAL_ID);
    voxyColortex3 = vec4(VOXY_LOD_SMOOTHNESS, VOXY_LOD_METALLIC,
                         (terrainMatId + 0.1) / 255.0, albedo.a);
    /* Nobody reads gaux1 for a non-water pixel; (0,0,0,1) keeps it neutral. */
    voxyColortex4 = vec4(0.0, 0.0, 0.0, 1.0);
}

#undef VOXY_FRAME_TIME
