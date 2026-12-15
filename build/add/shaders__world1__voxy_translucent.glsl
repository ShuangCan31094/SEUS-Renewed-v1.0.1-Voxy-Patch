/*
================================================================================
 Voxy LOD patch -- TRANSLUCENT pass          (v4: "copy the pack's own water")
 Target pack : SEUS Renewed v1.0.1
================================================================================
 Voxy appends this file to its own fragment shader (quads.frag compiled with
 PATCHED_SHADER + TRANSLUCENT defined) and calls voxy_emitFragment() once for
 every visible translucent LOD fragment (water / ice / stained glass surfaces).

--------------------------------------------------------------------------------
 v4: WHAT CHANGED AND WHY
--------------------------------------------------------------------------------
 v2 / v3 tried to *imitate* the pack's water: a synthesised body colour plus a
 hand written sum of sine waves. It never matched, because SEUS Renewed does not
 shade water in the gbuffer pass at all. gbuffers_water.fsh only writes a
 deferred g-buffer, and every visible property of the water is produced later by
 composite2.fsh / composite3.fsh:

     gbuffers_water.fsh  ->  colortex0/2/3/4/5
     composite2.fsh      ->  deferred lighting, WaterFog(), finalComposite
     composite3.fsh      ->  WaterRefraction(), specular reflection, fresnel,
                             LandAtmosphericScattering() -> colortex6

 So "use the pack's own water rendering method" means: write the *same*
 g-buffer the pack writes, and let the pack's own composite passes do the rest.
 This file no longer contains any invented shading. What it ports, verbatim, is
 listed in the shared block below (with line numbers into the original pack).

 The waves therefore come out of the same noisetex lookup, with the same octave
 weights, the same animation times and the same slope constant
 (20 * WAVE_HEIGHT / sampleDistance = 20 * 0.75 / 13). Only the fetch changed:

   texture2D(noisetex, coord)   ->   textureLod(noisetex, coord, 0.0)

 because Voxy discards helper invocations before this code runs, which makes
 implicit-derivative sampling undefined (the pack's own wiki, "Notes &
 Limitations"). textureSmooth() already does its bilinear blend by hand, so
 pinning LOD 0 changes nothing about the result. noisetex is requested through
 voxy.json's "samplers" map.

 The pack writes the water albedo as pure black. That is deliberate: the water's
 colour comes from WaterFog(), which mixes in "waterFogColor * 40" driven by the
 thickness of the water column. This file does the same, i.e. colortex0 gets
 (0,0,0). To make WaterFog actually work, see "WATER COLUMN" below.

--------------------------------------------------------------------------------
 WATER COLUMN (the one thing Voxy cannot hand the pack -- and how we bridge it)
--------------------------------------------------------------------------------
 WaterFog() measures the water column as

     waterDepth = distance(viewPos, viewPosTransparent)

 where viewPos comes from depthtex1 (no translucents -> the sea floor) and
 viewPosTransparent from gdepthtex, the legacy alias of depthtex0 (everything ->
 the water surface). For vanilla water those two buffers bracket the surface
 correctly. For Voxy LOD geometry the two depths collapse onto each other, so
 waterDepth = 0, visibility = 1/exp(0) = 1, and

     color = mix(waterFogColor * 40.0, color, saturate(visibility))

 degenerates into "return color" -- the water loses its body entirely and only
 the reflection survives.

 Voxy offers no second depth for its LOD geometry, so the column is *modelled*
 from the one geometric fact that is actually available: Voxy hands the fragment
 its depth, hence its distance and the view ray's depression angle. Along a ray
 that enters a water surface at grazing incidence the path through the water is

     column = seaDepth / sin(depression)

 which is exactly the quantity WaterFog wants. A single well understood constant
 (the assumed sea floor depth below the surface) therefore restores a real
 gradient: water low on the screen stays thin, water near the horizon becomes
 opaque -- the same trend the vanilla water shows at distance.

 The number is handed to the pack through colortex2.b. That channel is free for a
 water pixel: GetGbufferData() in composite2.fsh / composite3.fsh only ever reads
 .rg of gnormal, and gbuffers_water.fsh writes a hard 0.0 there
 ("gl_FragData[1] = vec4(EncodeNormal(texNormal), 0.0, tex.a)"). composite2.fsh
 now carries a small, clearly marked hook at the top of WaterFog() that reads the
 channel back and does

     waterDepth = max(waterDepth, value * VOXY_LOD_COLUMN_SCALE)

 It is reached only while the eye is out of water and only for a pixel the pack
 has already classified as water or ice, so a vanilla water pixel - whose blue
 channel is a hard 0.0 - is a provable no-op, and behaviour never changes for a
 build that does not run this patch.

--------------------------------------------------------------------------------
 KNOWN LIMITS (documented, not bugs)
--------------------------------------------------------------------------------
 * WATER_PARALLAX is OFF in this patch (the pack enables it, gbuffers_water.fsh:26).
   GetWaterParallaxCoord() runs GetWaves() inside a loop of up to 120 iterations,
   i.e. up to 720 noise fetches per fragment. That is affordable for the small
   patch of water a player sees up close, not for a LoD ocean covering half the
   screen. Set VOXY_LOD_WATER_PARALLAX to 1 to match the pack exactly.
 * RAIN_SPLASH_EFFECT is NOT ported. It reads gaux1/gaux2/gaux3 as ripple
   textures (gbuffers_water.fsh:409-455), but in this pass those are exactly the
   buffers being rendered into. Clear weather is unaffected: the pack's own term
   collapses to a no-op when rainStrength < 0.01.
 * A resource pack normal map cannot be used: Voxy's LOD atlas has a completely
   different layout from the vanilla block atlas. The pack's own water path only
   uses the normal map for ice and stained glass, and it is flat (0.5,0.5) when
   no map is present, which is what is written here.
 * Seeing the sea floor *through* LoD water is impossible with this g-buffer
   layout: the refraction in composite3 samples colortex6 at a *shifted* screen
   position, but the LoD water surface has overwritten the sea floor's g-buffer
   at every pixel it covers. The water is therefore rendered like the pack's own
   DEEP water - surface only, which is also what the pack shows for deep ocean.

--------------------------------------------------------------------------------
 OTHER CONTRACT DETAILS
--------------------------------------------------------------------------------
 * layout(location = k) lands on colortex number drawBuffers[k], so with
   "translucentDrawBuffers": [0, 2, 3, 4, 5] the locations map to
   0->c0, 1->c2, 2->c3, 3->c4, 4->c5 == the pack's DRAWBUFFERS:02345.
 * ALPHA VALUES. gbuffers_water.fsh is a BLENDED pass. Iris turns alpha blending
   on by default for the programs that draw transparent geometry - gbuffers_water
   among them - with the parameters "SRC_ALPHA ONE_MINUS_SRC_ALPHA ONE
   ONE_MINUS_SRC_ALPHA", and SEUS overrides nothing in shaders.properties, so the
   pack's water really does blend. That is why it writes "tex = vec4(0,0,0,0.2)"
   at :483 and then forwards tex.a and tex.a * 5.0 at :547-566: 0.2 lets the LOD /
   vanilla sea floor below show through the albedo buffer, and the * 5.0 cancels
   it back to a solid 1.0 where a solid write is wanted.
   The same values are written here, and voxy.json asks Voxy for the same blend
   state, so LoD water composites over the LOD sea floor under it exactly the way
   vanilla water composites over the vanilla sea floor.
 * The single exception is colortex2, which carries the modelled water column in
   its blue channel (see WATER COLUMN). voxy.json disables blending for that one
   attachment so the column cannot be blended with the sea floor; the pack's own
   alpha there is never stored anyway, because colortex2 is its "gnormal" buffer,
   declared RGB16.
 * colortex3 is the pack's "composite" buffer, declared RGB8, so (materialID +
   0.1) / 255 quantises back to the integer GetMaterialMask() (:249) compares
   against.
 * uniforms / samplers / ssbos must NOT be declared here, Voxy injects them.
================================================================================
*/

/* ---------------------------------------------------------------- outputs --
 * indices correspond to "translucentDrawBuffers": [0, 2, 3, 4, 5]
 * (identical to gbuffers_water.fsh's DRAWBUFFERS:02345)
 */
layout(location = 0) out vec4 voxyColortex0;   /* albedo    -- black, see header  */
layout(location = 1) out vec4 voxyColortex2;   /* normal + modelled water column  */
layout(location = 2) out vec4 voxyColortex3;   /* lightmap + material id          */
layout(location = 3) out vec4 voxyColortex4;   /* water normal == gaux1           */
layout(location = 4) out vec4 voxyColortex5;   /* transparent albedo == gaux2     */
layout(location = 5) out vec4 voxyColortex8;   /* v36: LOD marker (r=1 on LOD) */

/* ------------------------------------------------------------ tunables -----
 * The wave constants are the pack's own values, not tuned by hand.
 */
#define VOXY_LOD_WAVE_HEIGHT       0.75  /* gbuffers_water.fsh:24               */
#define VOXY_LOD_SAMPLE_DISTANCE   13.0  /* gbuffers_water.fsh:270              */
#define VOXY_LOD_ANIM_SPEED        1.0   /* gbuffers_water.fsh:77               */

/* --- the WaterFog bridge ---------------------------------------------------
 * colortex2.b carries the modelled column "VOXY_LOD_SEA_DEPTH / sin(view
 * depression)", clamped to VOXY_LOD_MAX_COLUMN (= ln(100) / 0.20, the column
 * at which the pack's own WaterFog fogDensity 0.20 reaches 1% visibility).
 *
 * Since v8 this value is the LoD-water MARKER (> 0) and the ICE column only:
 * for WATER the composite bridges (VOXY_LOD_SKY_DEPTH in composite2.fsh /
 * composite3.fsh) derive the real column from the ocean floor's baked
 * skylight in colortex1.g - vanilla skylight loses 1 level per block of
 * water, so the vertical depth below the surface is 15 - sky, which is the
 * same quantity the pack measures from its two depth buffers for vanilla
 * water. That gives LoD water the same transparency gradient as the
 * rendered chunks: shallow floor -> clear water, deep ocean -> saturated
 * fog. VOXY_LOD_SEA_DEPTH still feeds ice and the VOXY_LOD_SKY_DEPTH = 0
 * fallback (raise it for a heavier sea, lower it for a lighter one).
 * These five values must match voxy_opaque.glsl.
 */
#define VOXY_LOD_SEA_DEPTH         14.0
#define VOXY_LOD_MAX_COLUMN        23.0
#define VOXY_LOD_MIN_SIN           0.02  /* grazing cap, keeps the divide sane  */
#define VOXY_LOD_COLUMN_SCALE     128.0  /* colortex2 is RGB16, so this is fine */

/* 1 = enable WATER_PARALLAX like the pack does. Read the header first: this is
 * up to 120 extra GetWaves() calls per fragment. 0 = pack look without it. */
#define VOXY_LOD_WATER_PARALLAX    1   /* match pack WATER_PARALLAX (gbuffers_water.fsh:26) */

/* SEUS material ids (composite2.fsh:430/432/434). */
#define VOXY_LOD_MAT_ID_WATER      6.0
#define VOXY_LOD_MAT_ID_ICE        8.0
#define VOXY_LOD_MAT_ID_GLASS      7.0

/* Iris hands mc_Entity.x through as customId. With NO block.properties (this
 * pack) Iris uses the pre-1.13 numerical table, so water is 8/9 and ice is 79.
 * Iris reports an unassigned block as -1.0, and some Iris/Voxy builds hand a
 * plain 0 to Voxy instead, so anything <= 0 counts as water HERE.
 *
 * That is only safe in this pass: the translucent layer is overwhelmingly water,
 * and demoting it to the terrain material would silently kill the entire
 * reflection path. voxy_opaque.glsl must NOT use this fallback. */
#define VOXY_LOD_UNMAPPED_IS_WATER 1

/* Set to 1 to replace the LOD water with a colour code instead of shading it.
 * One screenshot then answers "did the patch recognise the water at all":
 *   colortex0 R = raw customId remapped as 0.5 + id*0.05
 *   colortex0 G = 1.0 when classified as water
 *   colortex0 B = 0.60 when drawn by this file (0.25 = voxy_opaque.glsl)
 *   colortex5 R = modelled water column / VOXY_LOD_COLUMN_SCALE, 0..1
 * Leave at 0 for normal rendering. */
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

/* v11-side: side-normal switch. Kept OUTSIDE the shared block so the water
 * helper section stays byte-identical to voxy_opaque.glsl. */
#define VOXY_LOD_SIDE_NORMAL 1

/* v12: cutout/translucent normal alignment (shared macro for both patches). */
#define VOXY_LOD_CUTOUT_SIDE_NORMAL 1

/* ------------------------------------------------------------- main hook --- */

/* gbuffers_water.fsh:84 hard-codes FRAME_TIME = frameTimeCounter * ANIMATION_SPEED. */
#define VOXY_FRAME_TIME (frameTimeCounter * VOXY_LOD_ANIM_SPEED)

void voxy_emitFragment(VoxyFragmentParameters parameters) {

    /* v36: mark this fragment as Voxy LOD (original chunks leave colortex8=0) */
    voxyColortex8 = vec4(1.0, 0.0, 0.0, 1.0);

    /* ------------------------------------------------------ lightmap ------
     * parameters.lightMap is a 0..1 uv into Minecraft's 16x16 lightmap,
     * x = block light, y = sky light. gbuffers_water.fsh:490-491 scales BOTH
     * channels with 33.05 (terrain uses 33.75 on the sky channel).
     */
    vec2 lightmap;
    lightmap.r = clamp((parameters.lightMap.x * 33.05 / 32.0) - 1.05 / 32.0, 0.0, 1.0);
    lightmap.g = clamp((parameters.lightMap.y * 33.05 / 32.0) - 1.05 / 32.0, 0.0, 1.0);

    /* ------------------------------------------------------ material ------
     * In this pass every fragment is a fluid, ice or glass. An id of -1 (Iris:
     * "not assigned") or 0 is treated as water - demoting it to the terrain
     * material would silently disable the whole reflection path.
     */
    int blockId = int(parameters.customId);
    bool isWater = voxyIsWaterId(blockId);
#if VOXY_LOD_UNMAPPED_IS_WATER
    isWater = isWater || blockId <= 0;
#endif
    bool isIce = !isWater && voxyIsIceId(blockId);

    float materialId = isWater ? VOXY_LOD_MAT_ID_WATER
                     : isIce   ? VOXY_LOD_MAT_ID_ICE
                               : VOXY_LOD_MAT_ID_GLASS;
    float isIceSigned = isIce ? 1.0 : 0.0;

    /* ------------------------------------------- positions (from depth) ----
     * worldRaw is whatever frame Voxy's vxViewProj uses. Voxy renders
     * camera-relative for precision, in which case vxModelViewInv's translation
     * is ~0, and the pack's `worldPosition` (= viewPos + cameraPosition) has to
     * be rebuilt with Iris' cameraPosition. If Voxy already uses absolute world
     * coordinates that translation is the camera's real position, thousands of
     * blocks out, and worldRaw is used as is.
     *
     * The absolute world position matters: GetWaves() slices the wave field with
     * position.xz / 20, so the phase must not move with the camera.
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

    /* View direction, in world space. Only the ray's vertical slope is needed. */
    vec3 dirWorld = normalize(mat3(vxModelViewInv) * normalize(viewPos));

    /* -------------------------------------------------- water column ------
     * See the header: the pack measures the column from two depth buffers it
     * cannot get on LoD geometry, so it is modelled from the view ray's
     * depression angle instead.
     */
    float sinDepression = max(-dirWorld.y, VOXY_LOD_MIN_SIN);
    float waterColumn = min(VOXY_LOD_SEA_DEPTH / sinDepression, VOXY_LOD_MAX_COLUMN);
    float columnEncoded = clamp(waterColumn / VOXY_LOD_COLUMN_SCALE, 0.0, 1.0);

    /* ------------------------------------------------------- normal -------
     * Waves only on the horizontal water surface, exactly like the pack (which
     * relies on Minecraft only emitting a water quad where water meets air).
     * Ice and glass get the flat normal the pack gets from a missing normal map.
     *
     * The camera facing correction is applied to the FACE normal, before the
     * TBN is built, so it is a single decision per fragment: running it on the
     * wave normal instead would flip individual wavelets at grazing incidence
     * and speckle the reflection.
     */
    vec3 faceNormalWorld = voxyFaceNormal(parameters.face);
    vec3 faceNormalView  = normalize(mat3(vxModelView) * faceNormalWorld);
#if VOXY_LOD_CUTOUT_SIDE_NORMAL
    /* v12: ice / stained glass use texNormal (plain geometric face normal) in
     * gbuffers_water.fsh:538-542, which is NEVER camera-flipped - on ANY face.
     * Apply that to all faces (v11-side only skipped vertical faces).  Water is
     * untouched: its horizontal wave normal still faces the camera. */
    bool iceGlassSide = !isWater;   /* ice + stained glass, every face */
#else
#if VOXY_LOD_SIDE_NORMAL
    bool iceGlassSide = !isWater && (parameters.face >> 1u) != 0u;
#else
    bool iceGlassSide = false;
#endif
#endif
    if (!iceGlassSide && dot(faceNormalView, viewPos) > 0.0) faceNormalView = -faceNormalView;

    bool horizontal = (parameters.face >> 1u) == 0u;

    vec3 waterNormalView;
    if (isWater && horizontal) {
        mat3 tbn = voxyBuildTbn(faceNormalWorld, faceNormalView, mat3(vxModelView));
        vec3 wavesNormal = voxyGetWavesNormal(worldPos, 1.0, tbn, viewPos,
                                              isIceSigned, VOXY_FRAME_TIME);
        waterNormalView = normalize(wavesNormal * tbn);   /* tangent -> view   */
    } else {
        /* gbuffers_water.fsh:542  waterNormal = mix(waterNormal, texNormal,
         * isice + isStainedGlass) -- with no resource pack normal map texNormal
         * is the flat face normal for both ice and stained glass. */
        waterNormalView = faceNormalView;
    }

    /* The pack's own normal slots.
     * gbuffers_water.fsh:538-549
     *   texNormal = texture2D(normals, texcoord.st).rgb * 2 - 1;   texNormal *= tbn
     * Without a normal map that texture is flat, so texNormal is the face normal
     * itself and c2 gets EncodeNormal(texNormal). For pure water composite3
     * replaces the shading normal with colortex4 anyway.
     */
    vec2 texNormalEnc   = voxyEncodeNormal(faceNormalView);
    vec2 waterNormalEnc = voxyEncodeNormal(waterNormalView);

    /* ------------------------------------------------ lightmap curve ------
     * gbuffers_water.fsh:544-545. Note this is the *water* stage's own
     * CurveBlockLightTorch (falloff 10), not the one in composite2.fsh.
     */
    float torchLight = voxyCurveBlockLightTorch(lightmap.r);
    torchLight = pow(torchLight, 0.25);

    /* ------------------------------------------------------- output -------
     * gbuffers_water.fsh:481-566, one for one. For water / ice / glass the pack
     * forces the albedo to (0,0,0): the colour is produced by WaterFog() in
     * composite2.fsh, which the modelled water column above feeds.
     * colortex1 is deliberately NOT written by the water stage - the block
     * behind the water already put its lightmap there.
     */
#if VOXY_LOD_DEBUG
    voxyColortex0 = vec4(clamp(0.5 + float(blockId) * 0.05, 0.0, 1.0),
                         isWater ? 1.0 : 0.0, 0.60, 1.0);
    voxyColortex2 = vec4(0.5, 0.5, 0.0, columnEncoded);
    voxyColortex3 = vec4(torchLight, lightmap.g, (1.0 + 0.1) / 255.0, 1.0);
    voxyColortex4 = vec4(0.5, 0.5, 0.0, 1.0);
    voxyColortex5 = vec4(columnEncoded, isIce ? 1.0 : 0.0, 0.0, 1.0);
    return;
#endif

    voxyColortex0 = vec4(0.0, 0.0, 0.0, 0.2);                     /* :483 / :547 */
    voxyColortex2 = vec4(texNormalEnc, (isWater || isIce) ? columnEncoded : 0.0, 0.2);
    voxyColortex3 = vec4(torchLight, lightmap.g, (materialId + 0.1) / 255.0, 1.0);
    voxyColortex4 = vec4(waterNormalEnc, 0.0, 1.0);               /* :565        */
    voxyColortex5 = vec4(parameters.sampledColour.rgb, parameters.sampledColour.a);
}

#undef VOXY_FRAME_TIME
