#version 120

/* RENDERTARGETS: 11 */

varying vec4 color;
varying vec4 texcoord;

uniform sampler2D texture;

void main() {
	vec4 albedo = texture2D(texture, texcoord.st) * color;
	if (albedo.a < 0.01)
		discard;

	float a = clamp(albedo.a, 0.0, 1.0);
	vec3 outRgb = clamp(albedo.rgb, 0.0, 1.0);

	gl_FragData[0] = vec4(outRgb * a, a);
}
