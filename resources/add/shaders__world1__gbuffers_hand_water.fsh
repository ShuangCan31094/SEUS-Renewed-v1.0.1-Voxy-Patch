#version 120

/* DRAWBUFFERS:9 */

varying vec4 color;
varying vec4 texcoord;
varying vec3 normal;

varying float iswater;
varying float isice;
varying float isStainedGlass;

uniform sampler2D texture;
uniform vec3 sunPosition;

void main() {
	vec4 tex = texture2D(texture, texcoord.st) * color;
	if (tex.a < 0.01)
		discard;

	vec3 n = normalize(normal);
	float sunDot = dot(n, normalize(sunPosition)) * 0.5 + 0.5;
	float keyDot = dot(n, normalize(vec3(0.35, 0.85, 0.42))) * 0.5 + 0.5;
	float faceShade = clamp(mix(keyDot, sunDot, 0.45) * 0.65 + 0.48, 0.45, 1.15);

	float a = clamp(tex.a, 0.01, 1.0);
	float packedAlpha = (isice > 0.5) ? (0.25 + a * 0.24) : (0.55 + a * 0.44);

	gl_FragData[0] = vec4(tex.rgb * faceShade, packedAlpha);
}
