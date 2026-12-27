import Foundation

/// Metal Compute Shaders for Apple Silicon GPU:
/// 1. `render_scene`: Studio PBR sphere-tracing (GGX, soft shadows, AO, 1-bounce reflection, procedural textures, ACES)
///    + Ortho grid mode + Cross-Section SDF contour mode + 3D-print Overhang heatmap mode.
/// 2. `eval_sdf_grid`: Ultra-fast 3D voxel SDF evaluation for Marching Cubes mesh export.
public enum MetalShaderSource {
    public static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct GPUOp {
        int32_t opcode;
        int32_t i0;
        int32_t i1;
        int32_t i2;
        float4 p0;
        float4 p1;
        float4 p2;
    };

    struct GPUMaterial {
        float4 colorAndMetallic;   // rgb = linear color, w = metallic
        float4 roughEmitPatScale;  // x = roughness, y = emission, z = pattern, w = patternScale
    };

    struct RenderUniforms {
        uint32_t width;
        uint32_t height;
        uint32_t opCount;
        uint32_t matCount;

        float4 camEye;     // xyz = eye, w = fovRad
        float4 camTarget;  // xyz = target, w = orthoScale (if >0, ortho mode!)
        float4 camUp;      // xyz = up, w = floorZ

        float4 sceneCenter; // xyz = center, w = sceneRadius
        float4 keyLightPos; // xyz = pos, w = power
        float4 keyLightCol; // rgb = color, w = mode (0=beauty, 1=orthoGrid, 2=section, 3=overhang)
        float4 studioCfg;   // x = spp, y = studioPreset (0=warm,1=cool,2=dark,3=daylight), z = sliceY, w = hasFloor
    };

    struct GridUniforms {
        uint32_t nx;
        uint32_t ny;
        uint32_t nz;
        uint32_t opCount;
        float4 boxMin;
        float4 boxStep;
    };

    // Exact SDF evaluator matching CPU SDFEvaluator bit-for-bit
    inline float2 evalSDF(device const GPUOp* ops, uint32_t opCount, float3 worldP) {
        float2 uv = 0.0f;
        float minD2 = INFINITY;
        bool inside = false;
        float3 pStack[8];
        int pTop = 0;
        float3 p = worldP;

        float2 dStack[24];
        int dTop = 0;

        for (uint32_t idx = 0; idx < opCount; ++idx) {
            GPUOp op = ops[idx];
            switch (op.opcode) {
                case 0: { // Box
                    float3 q = abs(p) - op.p0.xyz;
                    float d = length(max(q, 0.0f)) + min(max(q.x, max(q.y, q.z)), 0.0f) - op.p0.w;
                    dStack[dTop++] = float2(d, 0.0f);
                    break;
                }
                case 1: { // Sphere
                    dStack[dTop++] = float2(length(p) - op.p0.x, 0.0f);
                    break;
                }
                case 2: { // Cylinder (Z-up)
                    float dxy = length(p.xy) - op.p0.x;
                    float dz = abs(p.z) - op.p0.y;
                    float d = length(max(float2(dxy, dz), 0.0f)) + min(max(dxy, dz), 0.0f) - op.p0.z;
                    dStack[dTop++] = float2(d, 0.0f);
                    break;
                }
                case 3: { // Capped Cone (Z-up)
                    float r1 = op.p0.x, r2 = op.p0.y, h = op.p0.z;
                    float2 q = float2(length(p.xy), p.z);
                    float2 k1 = float2(r2, h);
                    float2 k2 = float2(r2 - r1, 2.0f * h);
                    float2 ca = float2(q.x - min(q.x, q.y < 0.0f ? r1 : r2), abs(q.y) - h);
                    float t = clamp(dot(k1 - q, k2) / max(dot(k2, k2), 1e-8f), 0.0f, 1.0f);
                    float2 cb = q - k1 + k2 * t;
                    float s = (cb.x < 0.0f && ca.y < 0.0f) ? -1.0f : 1.0f;
                    dStack[dTop++] = float2(s * sqrt(min(dot(ca, ca), dot(cb, cb))), 0.0f);
                    break;
                }
                case 4: { // Torus
                    float2 q = float2(length(p.xy) - op.p0.x, p.z);
                    dStack[dTop++] = float2(length(q) - op.p0.y, 0.0f);
                    break;
                }
                case 5: { // Capsule
                    float3 a = op.p0.xyz, b = op.p1.xyz;
                    float3 pa = p - a, ba = b - a;
                    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-8f), 0.0f, 1.0f);
                    dStack[dTop++] = float2(length(pa - ba * h) - op.p0.w, 0.0f);
                    break;
                }
                case 13: { // Single-start screw thread
                    float phase = p.z/op.p0.z - atan2(p.y,p.x)*op.p1.x;
                    float drop = clamp((abs(phase-round(phase))-0.0625f)/0.375f,0.0f,1.0f);
                    float dr = length(p.xy)-op.p0.x;
                    float flank = (dr+op.p0.w*drop)*op.p1.y;
                    float radial = max(dr,min(dr+op.p0.w,flank));
                    dStack[dTop++] = float2(max(radial,abs(p.z)-op.p0.y),0.0f);
                    break;
                }
                case 6: { // Hex prism
                    const float3 k = float3(-0.866025404f, 0.5f, 0.577350269f);
                    float3 q = abs(p);
                    q.xy -= 2.0f * min(dot(k.xy, q.xy), 0.0f) * k.xy;
                    float2 d = float2(
                        length(q.xy - float2(clamp(q.x, -k.z * op.p0.x, k.z * op.p0.x), op.p0.x)) * sign(q.y - op.p0.x),
                        q.z - op.p0.y
                    );
                    dStack[dTop++] = float2(min(max(d.x, d.y), 0.0f) + length(max(d, 0.0f)), 0.0f);
                    break;
                }
                case 7: {
                    uv = op.i0 == 1 ? float2(length(p.xy), p.z) : p.xy;
                    minD2 = INFINITY;
                    inside = false;
                    break;
                }
                case 8: {
                    float4 edge = op.p0;
                    if (op.i0 == 2) {
                        float4 span = op.p2;
                        if ((span.z == 0 && p.z < span.x) || (span.w == 0 && p.z >= span.y)) break;
                        edge += op.p1 * clamp((p.z-span.x)/(span.y-span.x),0.f,1.f);
                    }
                    float2 a = edge.xy, b = edge.zw, e = b-a, q = uv-a;
                    float2 delta = q - e * clamp(dot(q,e)/dot(e,e), 0.0f, 1.0f);
                    minD2 = min(minD2, dot(delta,delta));
                    if ((a.y > uv.y) != (b.y > uv.y) && q.x < e.x * q.y / e.y) inside = !inside;
                    break;
                }
                case 9: {
                    float d = (inside ? -1.f : 1.f) * sqrt(minD2);
                    float z = abs(p.z-op.p0.y) - op.p0.x;
                    if (op.i0 == 2) d *= op.p0.z;
                    float dist = op.i0 == 1 ? d : min(max(d,z),0.f) + length(max(float2(d,z),0.f));
                    dStack[dTop++] = float2(dist,0.f);
                    break;
                }
                case 10: { // Union
                    float2 b = dStack[--dTop];
                    float2 a = dStack[dTop - 1];
                    float k = op.p0.x;
                    if (k <= 1e-6f) {
                        dStack[dTop - 1] = (a.x <= b.x) ? a : b;
                    } else {
                        float h = max(k - abs(a.x - b.x), 0.0f) / k;
                        float dist = min(a.x, b.x) - h * h * k * 0.25f;
                        dStack[dTop - 1] = float2(dist, a.x <= b.x ? a.y : b.y);
                    }
                    break;
                }
                case 11: { // Subtract
                    float2 b = dStack[--dTop];
                    float2 a = dStack[dTop - 1];
                    float k = op.p0.x;
                    if (k <= 1e-6f) {
                        dStack[dTop - 1] = float2(max(a.x, -b.x), a.y);
                    } else {
                        float h = max(k - abs(-b.x - a.x), 0.0f) / k;
                        dStack[dTop - 1] = float2(max(a.x, -b.x) + h * h * k * 0.25f, a.y);
                    }
                    break;
                }
                case 12: { // Intersect
                    float2 b = dStack[--dTop];
                    float2 a = dStack[dTop - 1];
                    float k = op.p0.x;
                    if (k <= 1e-6f) {
                        dStack[dTop - 1] = (a.x >= b.x) ? a : b;
                    } else {
                        float h = max(k - abs(a.x - b.x), 0.0f) / k;
                        dStack[dTop - 1] = float2(max(a.x, b.x) + h * h * k * 0.25f, a.x >= b.x ? a.y : b.y);
                    }
                    break;
                }
                case 20: { // Round
                    dStack[dTop - 1].x -= op.p0.x;
                    break;
                }
                case 21: { // Shell
                    dStack[dTop - 1].x = abs(dStack[dTop - 1].x) - op.p0.x * 0.5f;
                    break;
                }
                case 22: { // SetMat
                    dStack[dTop - 1].y = float(op.i0);
                    break;
                }
                case 30: { // PushTransform
                    if (pTop < 8) pStack[pTop++] = p;
                    p = float3(
                        dot(op.p0.xyz, p) + op.p0.w,
                        dot(op.p1.xyz, p) + op.p1.w,
                        dot(op.p2.xyz, p) + op.p2.w
                    );
                    break;
                }
                case 31: { // PopTransform
                    if (pTop > 0) p = pStack[--pTop];
                    dStack[dTop - 1].x *= op.p0.x;
                    break;
                }
                case 32: { // PushMirror
                    if (pTop < 8) pStack[pTop++] = p;
                    if (op.i0 & 1) p.x = abs(p.x);
                    if (op.i0 & 2) p.y = abs(p.y);
                    if (op.i0 & 4) p.z = abs(p.z);
                    break;
                }
                case 33: { // PushRadial
                    if (pTop < 8) pStack[pTop++] = p;
                    float n = max(op.p0.x, 1.0f);
                    float an = 6.2831853f / n;
                    float angle = atan2(p.y, p.x);
                    float sector = round(angle / an) * an;
                    float c = cos(-sector), s = sin(-sector);
                    p = float3(c * p.x - s * p.y, s * p.x + c * p.y, p.z);
                    break;
                }
                case 34: { // PushTwist
                    if (pTop < 8) pStack[pTop++] = p;
                    float c = cos(op.p0.x * p.z), s = sin(op.p0.x * p.z);
                    p = float3(c * p.x - s * p.y, s * p.x + c * p.y, p.z);
                    break;
                }
                case 35: { // PushBend
                    if (pTop < 8) pStack[pTop++] = p;
                    float c = cos(op.p0.x * p.x), s = sin(op.p0.x * p.x);
                    p = float3(c * p.x - s * p.z, p.y, s * p.x + c * p.z);
                    break;
                }
                case 36: { // PushRepeat (exact for both odd & even counts)
                    if (pTop < 8) pStack[pTop++] = p;
                    float3 step = op.p0.xyz;
                    float3 cnt = op.p1.xyz;
                    if (step.x > 1e-6f && cnt.x > 1.0f) {
                        float halfSpan = (cnt.x - 1.0f) * 0.5f;
                        float id = clamp(round(p.x / step.x + halfSpan), 0.0f, cnt.x - 1.0f) - halfSpan;
                        p.x -= step.x * id;
                    }
                    if (step.y > 1e-6f && cnt.y > 1.0f) {
                        float halfSpan = (cnt.y - 1.0f) * 0.5f;
                        float id = clamp(round(p.y / step.y + halfSpan), 0.0f, cnt.y - 1.0f) - halfSpan;
                        p.y -= step.y * id;
                    }
                    if (step.z > 1e-6f && cnt.z > 1.0f) {
                        float halfSpan = (cnt.z - 1.0f) * 0.5f;
                        float id = clamp(round(p.z / step.z + halfSpan), 0.0f, cnt.z - 1.0f) - halfSpan;
                        p.z -= step.z * id;
                    }
                    break;
                }
                case 37: {
                    if (pTop < 8) pStack[pTop++] = p;
                    float4 row = ops[idx+1].p0;
                    for (int j=2;j<=op.i0;j++) {
                        float4 next = ops[idx+j].p0;
                        if (p.z <= next.z) {
                            row = mix(row,next,clamp((p.z-row.z)/(next.z-row.z),0.0f,1.0f));
                            break;
                        }
                        row = next;
                    }
                    p.xy = op.p0.xy+(p.xy-row.xy)/row.w;
                    idx += op.i0;
                    break;
                }
                case 38: {
                    if (pTop < 8) pStack[pTop++] = p;
                    int nx = op.i0, ny = op.i1;
                    float3 last = float3(nx-1,ny-1,op.i2-1);
                    float3 q = p;
                    for (int iter=0;iter<28;++iter) {
                        float3 g = clamp((q-op.p0.xyz)*op.p1.xyz, float3(0), last);
                        int3 cell = int3(min(floor(g),last-1.0f));
                        float3 t = g-float3(cell);
                        int k = idx+1+cell.x+nx*(cell.y+ny*cell.z);
                        float3 a = mix(ops[k].p0.xyz,ops[k+1].p0.xyz,t.x);
                        float3 b = mix(ops[k+nx].p0.xyz,ops[k+nx+1].p0.xyz,t.x);
                        k += nx*ny;
                        float3 c = mix(ops[k].p0.xyz,ops[k+1].p0.xyz,t.x);
                        float3 d = mix(ops[k+nx].p0.xyz,ops[k+nx+1].p0.xyz,t.x);
                        float3 next = p-mix(mix(a,b,t.y),mix(c,d,t.y),t.z);
                        if (all(q == next)) break;
                        q = next;
                    }
                    p = q;
                    idx += nx*ny*op.i2;
                    break;
                }
                case 39: { // PopSpace
                    if (pTop > 0) p = pStack[--pTop];
                    dStack[dTop - 1].x *= op.p0.x;
                    break;
                }
            }
        }
        return dTop > 0 ? dStack[dTop - 1] : float2(1e6f, 0.0f);
    }

    inline float2 mapScene(device const GPUOp* ops, uint32_t opCount, float3 p, float floorZ, float hasFloor) {
        float2 dObj = evalSDF(ops, opCount, p);
        if (hasFloor > 0.5f) {
            float dFloor = p.z - floorZ;
            if (dFloor < dObj.x) return float2(dFloor, -1.0f);
        }
        return dObj;
    }

    inline float3 calcNormal(device const GPUOp* ops, uint32_t opCount, float3 p, float eps, float floorZ, float hasFloor) {
        float2 e = float2(eps, -eps);
        return normalize(
            e.xyy * mapScene(ops, opCount, p + e.xyy, floorZ, hasFloor).x +
            e.yyx * mapScene(ops, opCount, p + e.yyx, floorZ, hasFloor).x +
            e.yxy * mapScene(ops, opCount, p + e.yxy, floorZ, hasFloor).x +
            e.xxx * mapScene(ops, opCount, p + e.xxx, floorZ, hasFloor).x
        );
    }

    inline float softShadow(device const GPUOp* ops, uint32_t opCount, float3 ro, float3 rd, float mint, float maxt, float k) {
        float res = 1.0f;
        float t = mint;
        for (int i = 0; i < 40; ++i) {
            float h = evalSDF(ops, opCount, ro + rd * t).x;
            res = min(res, k * h / max(t, 1e-5f));
            t += clamp(h, 0.0008f, maxt * 0.08f);
            if (res < 0.002f || t > maxt) break;
        }
        return clamp(res, 0.0f, 1.0f);
    }

    inline float calcAO(device const GPUOp* ops, uint32_t opCount, float3 pos, float3 nor, float scale, float floorZ, float hasFloor) {
        float occ = 0.0f;
        float sca = 1.0f;
        for (int i = 0; i < 5; ++i) {
            float h = scale * (0.015f + 0.085f * float(i) / 4.0f);
            float d = mapScene(ops, opCount, pos + h * nor, floorZ, hasFloor).x;
            occ += (h - d) * sca;
            sca *= 0.82f;
        }
        return clamp(1.0f - 2.6f * occ / max(scale, 1e-4f), 0.08f, 1.0f);
    }

    inline float3 proceduralColor(float3 baseCol, float3 p, int pat, float scale) {
        if (pat == 1) { // Linear walnut wood grain planks
            float g = p.y * scale * 2.2f + 0.55f * sin(p.x * scale * 0.45f + sin(p.y * scale * 0.9f));
            float ring = sin(g * 4.2f) * 0.5f + 0.5f;
            float fine = sin(p.y * scale * 24.0f + sin(p.x * scale * 2.0f)) * 0.5f + 0.5f;
            return mix(baseCol * 0.58f, baseCol * 1.24f, ring * 0.75f + fine * 0.25f);
        } else if (pat == 2) { // Carbon / fine checker weave
            float2 q = floor(p.xy * scale + p.z * scale);
            float c = fmod(abs(q.x + q.y), 2.0f);
            return mix(baseCol * 0.72f, baseCol * 1.22f, c);
        } else if (pat == 3) { // Brushed metal micro-grain
            float s = sin(p.z * scale * 6.0f + sin(p.x * scale) * 0.4f) * 0.5f + 0.5f;
            return baseCol * mix(0.92f, 1.05f, s);
        } else if (pat == 4) { // Marble veins
            float v = sin(p.x * scale * 2.5f + p.y * scale * 1.4f + 2.2f * sin(p.z * scale * 2.0f + sin(p.x * scale * 3.0f)));
            float vein = smoothstep(0.65f, 0.98f, abs(v));
            return mix(baseCol * 0.72f, baseCol, vein);
        } else if (pat == 5) { // Skyscraper illuminated window facade
            float3 g = p * scale;
            float2 cell = floor(float2(g.x + g.y, g.z * 1.45f));
            float2 f = fract(float2(g.x + g.y, g.z * 1.45f));
            float inWin = step(0.18f, f.x) * step(f.x, 0.82f) * step(0.28f, f.y) * step(f.y, 0.72f);
            float h = fract(sin(dot(cell, float2(127.1f, 311.7f))) * 43758.5453f);
            float lit = step(0.46f, h) * inWin;
            float3 winCol = mix(float3(1.15f, 0.78f, 0.34f), float3(0.32f, 0.76f, 1.15f), step(0.76f, h));
            return mix(baseCol, winCol * 1.75f, lit);
        } else if (pat == 6) { // Smart factory industrial floor grid + safety lanes
            float2 g = fract(p.xy * scale);
            float line = (g.x < 0.035f || g.y < 0.035f) ? 1.0f : 0.0f;
            return mix(baseCol, baseCol * 1.45f + float3(0.03f, 0.05f, 0.07f), line);
        }
        return baseCol;
    }

    inline float3 envColor(float3 rd, int preset) {
        float h = clamp(rd.z * 0.5f + 0.5f, 0.0f, 1.0f);
        if (preset == 2) { // Dark cinematic studio
            float3 lo = float3(0.015f, 0.020f, 0.032f);
            float3 hi = float3(0.065f, 0.095f, 0.165f);
            float rim = pow(max(0.0f, dot(rd, normalize(float3(-0.6f, 0.7f, 0.4f)))), 18.0f);
            return mix(lo, hi, pow(h, 0.75f)) + float3(0.25f, 0.45f, 0.75f) * rim;
        } else if (preset == 1) { // Cool tech studio
            float3 lo = float3(0.16f, 0.19f, 0.24f);
            float3 hi = float3(0.42f, 0.52f, 0.66f);
            float softbox = smoothstep(0.72f, 0.96f, dot(rd, normalize(float3(0.45f, -0.55f, 0.70f))));
            return mix(lo, hi, h) + float3(0.95f, 0.98f, 1.05f) * softbox * 1.3f;
        } else if (preset == 3) { // Daylight
            float3 lo = float3(0.32f, 0.36f, 0.40f);
            float3 hi = float3(0.35f, 0.58f, 0.92f);
            float sun = pow(max(0.0f, dot(rd, normalize(float3(0.55f, -0.45f, 0.70f)))), 64.0f);
            return mix(lo, hi, pow(h, 0.6f)) + float3(2.2f, 1.9f, 1.5f) * sun;
        }
        // 0: Warm product studio
        float3 lo = float3(0.18f, 0.17f, 0.16f);
        float3 hi = float3(0.48f, 0.46f, 0.44f);
        float softbox1 = smoothstep(0.74f, 0.95f, dot(rd, normalize(float3(0.50f, -0.55f, 0.68f))));
        float softbox2 = smoothstep(0.80f, 0.97f, dot(rd, normalize(float3(-0.72f, 0.35f, 0.55f))));
        return mix(lo, hi, h) + float3(1.45f, 1.36f, 1.22f) * softbox1 + float3(0.65f, 0.78f, 0.98f) * softbox2;
    }

    inline float3 shadeGGX(float3 N, float3 V, float3 L, float3 lightCol, float3 albedo, float metallic, float roughness) {
        float NdotL = max(dot(N, L), 0.0f);
        if (NdotL <= 0.0f) return float3(0.0f);
        float3 H = normalize(V + L);
        float NdotV = max(dot(N, V), 0.001f);
        float NdotH = max(dot(N, H), 0.0f);
        float VdotH = max(dot(V, H), 0.0f);

        float a = roughness * roughness;
        float a2 = a * a;
        float denom = (NdotH * NdotH * (a2 - 1.0f) + 1.0f);
        float D = a2 / (3.14159265f * denom * denom + 1e-6f);

        float k = (roughness + 1.0f);
        k = (k * k) / 8.0f;
        float G = (NdotV / (NdotV * (1.0f - k) + k)) * (NdotL / (NdotL * (1.0f - k) + k));

        float3 F0 = mix(float3(0.04f), albedo, metallic);
        float3 F = F0 + (1.0f - F0) * pow(1.0f - VdotH, 5.0f);

        float3 spec = (D * G * F) / max(4.0f * NdotV * NdotL, 0.001f);
        float3 kD = (1.0f - F) * (1.0f - metallic);
        return (kD * albedo / 3.14159265f + spec) * lightCol * NdotL;
    }

    inline float3 acesTonemap(float3 x) {
        const float a = 2.51f, b = 0.03f, c = 2.43f, d = 0.59f, e = 0.14f;
        return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0f, 1.0f);
    }

    kernel void render_scene(
        device const GPUOp* ops [[buffer(0)]],
        device const GPUMaterial* mats [[buffer(1)]],
        constant RenderUniforms& u [[buffer(2)]],
        device uchar4* outPixels [[buffer(3)]],
        uint2 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= u.width || gid.y >= u.height) return;

        float3 eye = u.camEye.xyz;
        float3 target = u.camTarget.xyz;
        float3 upHint = u.camUp.xyz;
        float3 fwd = normalize(target - eye);
        float3 right = normalize(cross(fwd, upHint));
        float3 up = cross(right, fwd);

        int mode = int(round(u.keyLightCol.w));
        int preset = int(round(u.studioCfg.y));
        int spp = max(1, int(round(u.studioCfg.x)));
        float floorZ = u.camUp.w;
        float hasFloor = u.studioCfg.w;
        float sceneR = max(u.sceneCenter.w, 0.05f);
        float maxDist = max(length(eye - target) + sceneR * 5.0f, 5.0f);
        float hitEps = clamp(sceneR * 0.0005f, 1e-5f, 0.0005f);

        // Mode 2: Cross-Section slice plane (Y = sliceY, viewed from -Y looking +Y)
        if (mode == 2) {
            float aspect = float(u.width) / float(u.height);
            float2 uv = ((float2(gid) + 0.5f) / float2(u.width, u.height)) * 2.0f - 1.0f;
            uv.y = -uv.y;
            float ortho = u.camTarget.w;
            float3 p = target + right * (uv.x * ortho * aspect) + up * (uv.y * ortho);
            float2 res = evalSDF(ops, u.opCount, p);
            float d = res.x;
            float gridStep = max(pow(10.0f, floor(log10(ortho * 0.5f))), 0.005f);
            float2 gcoord = abs(fract(float2(uv.x * ortho * aspect, uv.y * ortho) / gridStep + 0.5f) - 0.5f) / max(gridStep * 0.001f, 0.0001f);
            float3 col;
            if (d <= 0.0f) {
                // Inside solid cross-section: bright teal-orange thickness contour
                float depth = clamp(-d / (sceneR * 0.18f), 0.0f, 1.0f);
                col = mix(float3(0.98f, 0.48f, 0.14f), float3(0.16f, 0.72f, 0.85f), depth);
                float rings = 0.88f + 0.12f * cos(d * (140.0f / sceneR));
                col *= rings;
            } else {
                // Outside: dark technical blueprint + SDF iso-contours
                col = float3(0.08f, 0.10f, 0.14f);
                float rings = smoothstep(0.92f, 1.0f, cos(d * (90.0f / sceneR)));
                col += float3(0.14f, 0.22f, 0.34f) * rings * exp(-d * 3.0f / sceneR);
                // Subtle millimeter grid
                float gx = abs(fract((p.x) / gridStep + 0.5f) - 0.5f);
                float gz = abs(fract((p.z) / gridStep + 0.5f) - 0.5f);
                if (gx < 0.025f || gz < 0.025f) col += float3(0.05f, 0.07f, 0.10f);
            }
            // Crisp zero-level boundary line
            float edge = 1.0f - smoothstep(0.0f, ortho * 0.012f, abs(d));
            col = mix(col, float3(1.0f, 0.98f, 0.90f), edge);
            uchar4 px = uchar4(uchar3(clamp(col * 255.0f, 0.0f, 255.0f)), 255);
            outPixels[gid.y * u.width + gid.x] = px;
            return;
        }

        float3 accum = float3(0.0f);
        float aspect = float(u.width) / float(u.height);
        float tanHalfFov = tan(u.camEye.w * 0.5f);

        for (int s = 0; s < spp; ++s) {
            float2 jitter = float2(0.5f);
            if (spp == 2) {
                jitter = (s == 0) ? float2(0.25f, 0.25f) : float2(0.75f, 0.75f);
            } else if (spp >= 4) {
                int sx = s % 2, sy = (s / 2) % 2;
                jitter = float2(0.25f + 0.5f * float(sx), 0.25f + 0.5f * float(sy));
            }
            float2 uv = ((float2(gid) + jitter) / float2(u.width, u.height)) * 2.0f - 1.0f;
            uv.y = -uv.y;

            float3 ro, rd;
            if (u.camTarget.w > 0.0f) { // Orthographic
                float ortho = u.camTarget.w;
                ro = eye + right * (uv.x * ortho * aspect) + up * (uv.y * ortho);
                rd = fwd;
            } else { // Perspective
                ro = eye;
                rd = normalize(fwd + right * (uv.x * aspect * tanHalfFov) + up * (uv.y * tanHalfFov));
            }

            float t = 0.0f;
            float hitMat = -99.0f;
            bool hit = false;
            float floorFlag = (mode == 0) ? hasFloor : 0.0f;

            for (int i = 0; i < 200; ++i) {
                float3 p = ro + rd * t;
                float2 d = mapScene(ops, u.opCount, p, floorZ, floorFlag);
                if (d.x < hitEps) {
                    hit = true;
                    hitMat = d.y;
                    break;
                }
                t += max(d.x * 0.88f, hitEps * 1.5f);
                if (t > maxDist) break;
            }

            float3 col;
            if (!hit) {
                if (mode == 1) {
                    // Technical blueprint grid background for Ortho views
                    float ortho = u.camTarget.w;
                    float3 pPlane = ro + rd * length(target - eye);
                    float gridStep = max(pow(10.0f, floor(log10(ortho * 0.6f))), 0.005f);
                    float2 gp = float2(dot(pPlane - target, right), dot(pPlane - target, up));
                    float gx = abs(fract(gp.x / gridStep + 0.5f) - 0.5f);
                    float gy = abs(fract(gp.y / gridStep + 0.5f) - 0.5f);
                    col = float3(0.09f, 0.11f, 0.15f);
                    if (gx < 0.025f || gy < 0.025f) col += float3(0.06f, 0.09f, 0.13f);
                    if (abs(gp.x) < ortho * 0.006f || abs(gp.y) < ortho * 0.006f) col += float3(0.10f, 0.16f, 0.24f);
                } else if (mode == 3) {
                    col = float3(0.07f, 0.08f, 0.11f);
                } else {
                    col = envColor(rd, preset);
                }
            } else {
                float3 pos = ro + rd * t;
                float3 N = calcNormal(ops, u.opCount, pos, max(hitEps * 1.6f, 1.5e-4f), floorZ, floorFlag);
                float3 V = -rd;

                if (mode == 3) {
                    // 3D-Print Overhang & Surface Normal Diagnostic Heatmap
                    float nz = N.z;
                    float3 base;
                    if (pos.z <= floorZ + sceneR * 0.02f && nz < -0.5f) {
                        base = float3(0.22f, 0.62f, 0.96f); // Build-plate contact (safe blue)
                    } else if (nz < -0.7071f) {
                        base = float3(0.98f, 0.16f, 0.14f); // >45 deg overhang (needs support: RED)
                    } else if (nz < -0.45f) {
                        base = float3(0.98f, 0.72f, 0.12f); // 30-45 deg caution (YELLOW)
                    } else {
                        base = float3(0.18f, 0.78f, 0.46f); // Self-supporting (GREEN)
                    }
                    float ao = calcAO(ops, u.opCount, pos, N, sceneR, floorZ, 0.0f);
                    float diff = max(dot(N, normalize(float3(0.4f, -0.6f, 0.7f))), 0.0f) * 0.65f + 0.35f;
                    col = base * diff * ao;
                } else if (mode == 1) {
                    // Clean CAD Clay + Rim + Silhouette for Ortho Views
                    int midx = clamp(int(round(hitMat)), 0, int(u.matCount) - 1);
                    float3 base = mix(mats[midx].colorAndMetallic.rgb, float3(0.55f, 0.64f, 0.75f), 0.35f);
                    float ao = calcAO(ops, u.opCount, pos, N, sceneR, floorZ, 0.0f);
                    float diff = max(dot(N, normalize(float3(0.45f, -0.55f, 0.70f))), 0.0f) * 0.72f + 0.28f;
                    float rim = pow(1.0f - max(dot(N, V), 0.0f), 3.0f);
                    col = base * diff * ao + float3(0.15f, 0.25f, 0.35f) * rim;
                } else {
                    // Mode 0: Full Studio PBR Shading
                    float3 albedo;
                    float metallic, roughness, emission;
                    if (hitMat < -0.5f) {
                        // Studio cyclorama floor with seamless infinite horizon fade
                        float rDist = length(pos.xy - u.sceneCenter.xy) / max(sceneR * 1.4f, 0.15f);
                        float3 floorBase = (preset == 2) ? float3(0.055f, 0.06f, 0.075f) :
                                           (preset == 1) ? float3(0.24f, 0.27f, 0.32f) :
                                           float3(0.32f, 0.30f, 0.28f);
                        albedo = floorBase;
                        metallic = 0.0f;
                        roughness = 0.78f;
                        emission = 0.0f;
                    } else {
                        int midx = clamp(int(round(hitMat)), 0, int(u.matCount) - 1);
                        GPUMaterial m = mats[midx];
                        int patId = int(round(m.roughEmitPatScale.z));
                        albedo = proceduralColor(m.colorAndMetallic.rgb, pos, patId, m.roughEmitPatScale.w);
                        metallic = m.colorAndMetallic.w;
                        roughness = clamp(m.roughEmitPatScale.x, 0.04f, 1.0f);
                        emission = m.roughEmitPatScale.y;
                        if (patId == 5 && (albedo.x + albedo.y + albedo.z) > 1.3f) {
                            emission = max(emission, 1.6f);
                        }
                    }

                    float ao = calcAO(ops, u.opCount, pos, N, sceneR, floorZ, floorFlag);
                    float3 L1 = normalize(u.keyLightPos.xyz - pos);
                    float sh1 = softShadow(ops, u.opCount, pos + N * hitEps * 4.0f, L1, hitEps * 5.0f, sceneR * 4.0f, 12.0f);
                    float3 keyCol = u.keyLightCol.rgb * u.keyLightPos.w;

                    // Fill & Rim lights
                    float3 L2 = normalize(float3(-0.75f, -0.35f, 0.55f));
                    float3 L3 = normalize(float3(0.15f, 0.85f, 0.45f));
                    float3 fillCol = (preset == 2) ? float3(0.45f, 0.62f, 0.95f) : float3(0.70f, 0.78f, 0.95f);
                    float3 rimCol  = (preset == 2) ? float3(0.90f, 0.75f, 0.55f) : float3(0.95f, 0.88f, 0.78f);

                    float3 direct = float3(0.0f);
                    direct += shadeGGX(N, V, L1, keyCol, albedo, metallic, roughness) * sh1;
                    direct += shadeGGX(N, V, L2, fillCol * 0.55f, albedo, metallic, roughness) * (0.4f + 0.6f * ao);
                    direct += shadeGGX(N, V, L3, rimCol * 0.75f, albedo, metallic, roughness);

                    // Ambient + 1-bounce glossy reflection
                    float3 R = reflect(-V, N);
                    float3 reflCol = envColor(R, preset);
                    if (hitMat >= -0.5f && (metallic > 0.35f || roughness < 0.32f)) {
                        // Quick 1-bounce raymarch for real inter-object reflection
                        float rt = hitEps * 8.0f;
                        for (int ri = 0; ri < 32; ++ri) {
                            float3 rp = pos + N * hitEps * 4.0f + R * rt;
                            float2 rdHit = mapScene(ops, u.opCount, rp, floorZ, floorFlag);
                            if (rdHit.x < hitEps * 2.0f) {
                                if (rdHit.y >= -0.5f) {
                                    int rmi = clamp(int(round(rdHit.y)), 0, int(u.matCount) - 1);
                                    float3 rN = calcNormal(ops, u.opCount, rp, hitEps * 3.0f, floorZ, floorFlag);
                                    float rDiff = max(dot(rN, L1), 0.0f) * 0.8f + 0.25f;
                                    reflCol = mats[rmi].colorAndMetallic.rgb * rDiff + mats[rmi].colorAndMetallic.rgb * mats[rmi].roughEmitPatScale.y;
                                } else {
                                    reflCol = float3(0.22f, 0.21f, 0.20f);
                                }
                                break;
                            }
                            rt += max(rdHit.x, hitEps * 4.0f);
                            if (rt > sceneR * 3.0f) break;
                        }
                    }

                    float3 F0 = mix(float3(0.04f), albedo, metallic);
                    float NdotV = max(dot(N, V), 0.001f);
                    float3 F = F0 + (max(float3(1.0f - roughness), F0) - F0) * pow(1.0f - NdotV, 5.0f);
                    float3 kD = (1.0f - F) * (1.0f - metallic);
                    float3 envDiff = envColor(N, preset) * albedo * kD * 0.45f;
                    float3 envSpec = reflCol * F * (1.0f - roughness * 0.65f) * 0.85f;

                    col = direct + (envDiff + envSpec) * ao + albedo * emission;
                    if (hitMat < -0.5f) {
                        float rDist = length(pos.xy - u.sceneCenter.xy) / max(sceneR * 1.6f, 0.15f);
                        float fog = smoothstep(1.2f, 4.8f, rDist);
                        col = mix(col, envColor(rd, preset), fog);
                    }
                }
            }
            accum += col;
        }

        float3 color = accum / float(spp);
        if (mode == 0 || mode == 1) {
            color = acesTonemap(color * 1.12f);
            color = pow(clamp(color, 0.0f, 1.0f), float3(1.0f / 2.2f));
        }
        outPixels[gid.y * u.width + gid.x] = uchar4(uchar3(clamp(color * 255.0f, 0.0f, 255.0f)), 255);
    }

    kernel void eval_sdf_grid(
        device const GPUOp* ops [[buffer(0)]],
        constant GridUniforms& g [[buffer(1)]],
        device float2* outGrid [[buffer(2)]],
        uint3 gid [[thread_position_in_grid]]
    ) {
        if (gid.x >= g.nx || gid.y >= g.ny || gid.z >= g.nz) return;
        float3 p = g.boxMin.xyz + float3(gid) * g.boxStep.xyz;
        uint32_t idx = (gid.z * g.ny + gid.y) * g.nx + gid.x;
        outGrid[idx] = evalSDF(ops, g.opCount, p);
    }
    """
}
