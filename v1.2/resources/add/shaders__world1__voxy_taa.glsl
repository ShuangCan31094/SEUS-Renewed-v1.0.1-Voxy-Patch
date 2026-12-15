/*
================================================================================
 Voxy LOD patch -- TAA / projection jitter
 Target pack : SEUS Renewed v1.0.1
================================================================================
 Voxy wraps this file as the body of:

     vec2 taaShift() { <this file> }

 and applies the returned value as an NDC shift to every LOD vertex
 (quads3.vert: "pos.xy += taaOffset * pos.w").

 SEUS Renewed hard enables its own temporal jitter for all gbuffer geometry
 (see the "#define TAA_ENABLED" and TemporalJitterProjPos() in
 gbuffers_terrain.vsh / gbuffers_water.vsh / gbuffers_entities.vsh ...):

     pos.xy += ((bayerSequenceOffsets[int(mod(frameCounter, 12.0))] * 2.0 - 1.0)
                / vec2(viewWidth, viewHeight));

 The expression below is byte-for-byte the same offset, so LOD pixels land on
 exactly the same sub-pixel position as vanilla terrain does in that frame.
 Without it composite5.fsh's temporal accumulation would receive LOD pixels
 that jitter against the rest of the image and the far field would smear.
================================================================================
*/
{
    const vec2 bayerSequenceOffsets[16] = vec2[16](
        vec2(0, 3) / 16.0,    vec2(8, 11) / 16.0,  vec2(2, 1) / 16.0,    vec2(10, 9) / 16.0,
        vec2(12, 15) / 16.0,  vec2(4, 7) / 16.0,   vec2(14, 13) / 16.0,  vec2(6, 5) / 16.0,
        vec2(3, 0) / 16.0,    vec2(11, 8) / 16.0,  vec2(1, 2) / 16.0,    vec2(9, 10) / 16.0,
        vec2(15, 12) / 16.0,  vec2(7, 4) / 16.0,   vec2(13, 14) / 16.0,  vec2(5, 6) / 16.0);

    return ((bayerSequenceOffsets[int(mod(float(frameCounter), 12.0))] * 2.0 - 1.0)
            / vec2(max(viewWidth, 1.0), max(viewHeight, 1.0)));
}
