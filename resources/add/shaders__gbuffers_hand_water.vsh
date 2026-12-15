#version 120

varying vec4 color;
varying vec4 texcoord;
varying vec3 normal;

varying float iswater;
varying float isice;
varying float isStainedGlass;

attribute vec4 mc_Entity;

void main() {
	iswater = 0.0;
	isice = 0.0;
	isStainedGlass = 0.0;

	if (mc_Entity.y == 1.0) {
		iswater = 1.0;
	}
	if (mc_Entity.x == 79.0) {
		isice = 1.0;
		iswater = 0.0;
	}
	if (mc_Entity.x == 95.0 || mc_Entity.x == 160.0) {
		isStainedGlass = 1.0;
		iswater = 0.0;
	}

	color = gl_Color;
	texcoord = gl_TextureMatrix[0] * gl_MultiTexCoord0;
	normal = normalize(gl_NormalMatrix * gl_Normal);
	gl_Position = ftransform();
}
