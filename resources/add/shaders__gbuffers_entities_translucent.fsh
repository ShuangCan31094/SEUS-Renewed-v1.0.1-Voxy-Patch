#version 130

/*
 _______ _________ _______  _______  _ 
(  ____ \\__   __/(  ___  )(  ____ )( )
| (    \/   ) (   | (   ) || (    )|| |
| (_____    | |   | |   | || (____)|| |
(_____  )   | |   | |   | ||  _____)| |
      ) |   | |   | |   | || (      (_)
/\____) |   | |   | (___) || )       _ 
\_______)   )_(   (_______)|/       (_)

Do not modify this code until you have read the LICENSE.txt contained in the root directory of this shaderpack!

*/



////////////////////////////////////////////////////ADJUSTABLE VARIABLES/////////////////////////////////////////////////////////



#define LABPBR // Enables LabPBR 1.3 resource pack support.
///////////////////////////////////////////////////END OF ADJUSTABLE VARIABLES///////////////////////////////////////////////////



#include "Common.inc"

#define ENTITY_STATUS_COLOR // Enables vanilla Minecraft entity color changing (red when hurt, creeper flashing when exploding). 

/* RENDERTARGETS: 0,1,2,3,10 */

uniform sampler2D texture;
uniform sampler2D lightmap;
uniform sampler2D normals;
uniform sampler2D specular;
uniform sampler2D noisetex;
uniform float wetness;
uniform float frameTimeCounter;
uniform vec3 sunPosition;
uniform vec3 upPosition;
uniform ivec2 atlasSize;

uniform float near;
uniform float far;
uniform float viewWidth;
uniform float viewHeight;
uniform float aspectRatio;

varying vec4 color;
varying vec4 texcoord;
varying vec4 lmcoord;
varying vec3 worldPosition;
varying vec4 vertexPos;
varying mat3 tbnMatrix;

varying vec3 normal;
varying vec3 tangent;
varying vec3 binormal;
varying vec3 worldNormal;

varying vec2 blockLight;

varying float materialIDs;

varying float distance;

varying vec3 viewPos;

uniform vec4 entityColor;

float CurveBlockLightTorch(float blockLight)
{
	float falloff = 10.0;

	blockLight = exp(-(1.0 - blockLight) * falloff);
	blockLight = max(0.0, blockLight - exp(-falloff));

	return blockLight;
}


mat3 BuildCotangentFrame(vec3 N, vec3 p, vec2 uv)
{
	vec3 dp1 = dFdx(p);
	vec3 dp2 = dFdy(p);
	vec2 duv1 = dFdx(uv);
	vec2 duv2 = dFdy(uv);

	vec3 dp2perp = cross(dp2, N);
	vec3 dp1perp = cross(N, dp1);
	vec3 T = dp2perp * duv1.x + dp1perp * duv2.x;
	vec3 B = dp2perp * duv1.y + dp1perp * duv2.y;

	float tLenSq = dot(T, T);
	float bLenSq = dot(B, B);
	if (max(tLenSq, bLenSq) <= 1e-24)
	{
		vec3 up = abs(N.z) < 0.999 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0);
		vec3 fallbackT = normalize(cross(up, N));
		vec3 fallbackB = cross(N, fallbackT);
		return mat3(fallbackT, fallbackB, N);
	}

	T = (tLenSq > 1e-24) ? (T * inversesqrt(tLenSq)) : normalize(cross(B, N));
	B = (bLenSq > 1e-24) ? (B * inversesqrt(bLenSq)) : normalize(cross(N, T));
	return mat3(T, B, N);
}

vec2 SampleLabPBRHeightBevel(sampler2D normalMap, vec2 uv, float centerHeight)
{
	vec2 texSize = vec2(textureSize(normalMap, 0));
	if (texSize.x <= 1.0 || texSize.y <= 1.0)
		return vec2(0.0);

	vec2 texelStep = 1.0 / texSize;
	vec2 texelFrac = fract(uv * texSize);

	float hL = texture2D(normalMap, uv - vec2(texelStep.x, 0.0)).a;
	float hR = texture2D(normalMap, uv + vec2(texelStep.x, 0.0)).a;
	float hD = texture2D(normalMap, uv - vec2(0.0, texelStep.y)).a;
	float hU = texture2D(normalMap, uv + vec2(0.0, texelStep.y)).a;

	const float bevelWidth = 0.25;
	float edgeL = 1.0 - smoothstep(0.0, bevelWidth, texelFrac.x);
	float edgeR = smoothstep(1.0 - bevelWidth, 1.0, texelFrac.x);
	float edgeD = 1.0 - smoothstep(0.0, bevelWidth, texelFrac.y);
	float edgeU = smoothstep(1.0 - bevelWidth, 1.0, texelFrac.y);

	return vec2(
		(hL - centerHeight) * edgeL + (centerHeight - hR) * edgeR,
		(hD - centerHeight) * edgeD + (centerHeight - hU) * edgeU
	);
}

void main() 
{	

	vec4 albedo = texture2D(texture, texcoord.st);
	albedo *= color;


#ifdef ENTITY_STATUS_COLOR
	albedo.rgb = mix(albedo.rgb, entityColor.rgb, vec3(entityColor.a));
#endif



	//Fix wrong normals on some entities
	vec3 constructedNormal = normalize(cross(dFdx(viewPos), dFdy(viewPos)));

	if (dot(constructedNormal, normal) > 0.1)
	{
		constructedNormal = normal;
	}

	//vec2 lightmap;
	// lightmap.x = clamp((lmcoord.x * 33.05f / 32.0f) - 1.05f / 32.0f, 0.0f, 1.0f);
	// lightmap.y = clamp((lmcoord.y * 33.05f / 32.0f) - 1.05f / 32.0f, 0.0f, 1.0f);


	// CurveLightmapSky(lightmap.y);



	vec4 specTex = texture2D(specular, texcoord.st);
	vec4 normalTex = texture2D(normals, texcoord.st);

	#ifdef LABPBR
	float smoothness = clamp(specTex.r, 0.0, 0.92);
	float metallic = (specTex.g * 255.0 >= 229.5) ? 1.0 : specTex.g;
	float emissive = (specTex.a * 255.0 >= 254.5) ? 0.0 : clamp(specTex.a * (255.0 / 254.0), 0.0, 1.0);
	float materialAO = normalTex.b;
	vec3 rawAlbedoRgb = albedo.rgb;
	albedo.rgb *= materialAO;
	#else
	float smoothness = specTex.b;
	float metallic = specTex.g;
	float emissive = specTex.b;
	#endif





	#ifdef LABPBR
	vec2 normalXY = normalTex.rg * 2.0 - 1.0;
	float normalZ = sqrt(max(0.0, 1.0 - dot(normalXY, normalXY)));
	vec3 viewNormal = normalize(vec3(normalXY, normalZ)) * tbnMatrix;
	#else
	vec3 viewNormal = normalize(normalTex.xyz * 2.0 - 1.0) * tbnMatrix;
	#endif
	#ifdef LABPBR
	vec2 entNormalXY = normalTex.rg * 2.0 - 1.0;
	float entNormalZ = sqrt(max(0.0, 1.0 - dot(entNormalXY, entNormalXY)));
	vec2 heightBevel = SampleLabPBRHeightBevel(normals, texcoord.st, normalTex.a);
	vec3 entTangentNormal = normalize(vec3(entNormalXY + heightBevel * 1.5, entNormalZ));
	#else
	vec3 entTangentNormal = normalize(normalTex.xyz * 2.0 - 1.0);
	#endif
	mat3 cotangentTBN = BuildCotangentFrame(constructedNormal, viewPos, texcoord.st);
	vec3 mappedNormal = normalize(cotangentTBN * entTangentNormal);
	if (dot(mappedNormal, constructedNormal) > 0.0)
		constructedNormal = mappedNormal;
	vec2 normalEnc = EncodeNormal(constructedNormal.xyz);



	vec2 mcLightmap = blockLight.xy;

	mcLightmap.x = CurveBlockLightTorch(mcLightmap.x);
	mcLightmap.x = pow(mcLightmap.x, 0.25);
	mcLightmap.x += rand(vertexPos.xy + sin(frameTimeCounter)).x * (1.5 / 255.0);

	

	if (albedo.a < 0.01)
		discard;

	if (albedo.a >= 0.995)
	{
		gl_FragData[0] = vec4(albedo.rgb, 1.0);
		gl_FragData[1] = vec4(mcLightmap.xy, emissive, 1.0);
		gl_FragData[2] = vec4(normalEnc.xy, 0.0, 1.0);
		gl_FragData[3] = vec4(smoothness, metallic, (materialIDs + 0.1) / 255.0, 1.0);
		gl_FragData[4] = vec4(0.0, 0.0, 0.0, 0.0);
	}
	else
	{
		vec3 transN = (dot(normal, normal) > 1e-6) ? normalize(normal) : vec3(0.0, 1.0, 0.0);
		vec3 transSunDir = (dot(sunPosition, sunPosition) > 1e-6) ? normalize(sunPosition) : vec3(0.35, 0.85, 0.42);
		float transSunDot = dot(transN, transSunDir) * 0.5 + 0.5;
		float transKeyDot = dot(transN, normalize(vec3(0.35, 0.85, 0.42))) * 0.5 + 0.5;
		float transShade = clamp(mix(transKeyDot, transSunDot, 0.45) * 0.35 + 0.85, 0.80, 1.15);
		float transLight = clamp(max(blockLight.x, blockLight.y) * 0.75 + 0.25, 0.25, 1.0);
		float transA = clamp(albedo.a * 0.58, 0.0, 0.65);
		vec3 transRgb = clamp(rawAlbedoRgb * transShade * transLight, 0.0, 1.0);

		gl_FragData[0] = vec4(0.0, 0.0, 0.0, 0.0);
		gl_FragData[1] = vec4(0.0, 0.0, 0.0, 0.0);
		gl_FragData[2] = vec4(0.0, 0.0, 0.0, 0.0);
		gl_FragData[3] = vec4(0.0, 0.0, 0.0, 0.0);
		gl_FragData[4] = vec4(transRgb * transA, transA);
	}



}