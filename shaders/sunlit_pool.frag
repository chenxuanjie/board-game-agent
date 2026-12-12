#include <flutter/runtime_effect.glsl>

// SunlitPoolWebGLStage, default summer palette and full sunlight.
// xy = position in bottom-left UVs, z = age (s), w = attenuated strength.
uniform vec2 u_res;
uniform float u_flowTime;
uniform float u_count;
uniform vec4 u_ripples[16];
out vec4 fragColor;

mat2 rot(float a) {
  float c = cos(a), s = sin(a);
  return mat2(c, -s, s, c);
}

// 哈希函数用于柔和的马赛克瓷砖色阶微差
float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

// 写实泳池阳光焦散光网（锐利高亮的折射焦线）
float poolCaustics(vec2 p, float ft) {
  vec2 q = p;
  float v1 = 0.0;
  float amp = 0.56;
  for (int i = 0; i < 3; i++) {
    q = rot(0.62 + float(i) * 0.28) * q;
    q += vec2(
      sin(q.y * 1.7 + ft * (0.72 + float(i) * 0.14)),
      cos(q.x * 1.6 - ft * (0.64 + float(i) * 0.12))
    ) * 0.44;
    float c = abs(sin(q.x * 1.85 + cos(q.y * 1.65 + ft * 0.55)));
    v1 += pow(1.0 - c, 3.2) * amp;
    q *= 1.42;
    amp *= 0.56;
  }
  return clamp(v1, 0.0, 1.4);
}

// 在等比坐标空间 p 中分别计算环境微澜与交互环形水波高度（确保所有屏幕比例下水波都是正圆）
vec2 sampleWaterHeight(vec2 p, vec2 aspect, float flowT) {
  // 极柔和的自然浅水微澜
  float ambientH =
    sin(p.x * 7.5 + flowT * 1.15 + cos(p.y * 5.2 - flowT * 0.78)) * 0.0028 +
    cos(p.y * 8.6 - flowT * 0.96 + sin(p.x * 5.6 + flowT * 0.70)) * 0.0024;

  float rippleH = 0.0;
  for (int i = 0; i < 16; i++) {
    if (float(i) < u_count) {
      vec4 rp = u_ripples[i];
      float age = rp.z;
      vec2 center = rp.xy * aspect;
      float dist = length(p - center);
      // 真实浅水波前扩散速度
      float front = age * 0.36;
      // 随扩散逐渐柔和展宽的同心波包（2~3道清晰玻璃涟漪）
      float width = 0.068 + age * 0.042;
      float delta = (dist - front) / width;
      float env = exp(-delta * delta);
      // 平滑消除圆心奇异点尖刺
      float centerMask = smoothstep(0.0, 0.014, dist + front * 0.45);
      float wave = cos((dist - front) * 44.0);
      rippleH += wave * env * centerMask * 0.0145 * rp.w;
    }
  }
  return vec2(ambientH + rippleH, rippleH);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / u_res;
  uv.y = 1.0 - uv.y;
  float minDim = min(u_res.x, u_res.y);
  vec2 aspect = u_res / minDim;
  vec2 p = uv * aspect;

  // 在等比空间 p 内求有限差分梯度，避免宽屏/竖屏出现椭圆拉伸畸变
  float eps = 0.0032;
  vec2 hC = sampleWaterHeight(p, aspect, u_flowTime);
  float hX = sampleWaterHeight(p + vec2(eps, 0.0), aspect, u_flowTime).x;
  float hY = sampleWaterHeight(p + vec2(0.0, eps), aspect, u_flowTime).x;
  vec2 grad = vec2(hX - hC.x, hY - hC.x) / eps;

  // 清透自然的池底瓷砖光学折射偏移（克制不撕裂）
  vec2 refractedP = p + grad * 0.044;

  // === 1. 干净清透的浅蓝白泳池马赛克瓷砖网格 ===
  float tileScale = 11.5;
  vec2 tileUV = refractedP * tileScale;
  vec2 tileId = floor(tileUV);
  vec2 tileF = fract(tileUV);

  float groutX = smoothstep(0.0, 0.055, tileF.x) * (1.0 - smoothstep(0.945, 1.0, tileF.x));
  float groutY = smoothstep(0.0, 0.055, tileF.y) * (1.0 - smoothstep(0.945, 1.0, tileF.y));
  float groutMask = groutX * groutY;

  float tileVar = hash21(tileId);

  vec3 summerTileA = vec3(0.56, 0.85, 0.98);
  vec3 summerTileB = vec3(0.66, 0.90, 0.99);
  vec3 summerGrout = vec3(0.84, 0.96, 1.00);

  vec3 tileBase = mix(summerTileA, summerTileB, tileVar);
  float depthGrad = smoothstep(0.0, 1.0, uv.y);
  vec3 poolFloor = mix(summerGrout, tileBase, mix(0.68, 1.0, groutMask));
  poolFloor = mix(poolFloor * vec3(0.94, 0.98, 1.02), poolFloor * vec3(1.02, 1.01, 1.0), depthGrad);

  // 两条克制高级的泳池分道浅蓝标记线
  vec2 laneDist = abs(vec2(refractedP.x) - aspect.x * vec2(0.18, 0.82));
  vec2 lanes = 1.0 - smoothstep(vec2(0.002), vec2(0.012), laneDist);
  poolFloor = mix(poolFloor, vec3(0.16, 0.62, 0.88), (lanes.x + lanes.y) * 0.24);

  // === 2. 阳光穿透池水投射的实时焦散光网（带细微光学色散） ===
  vec2 causticPos = (refractedP + grad * 0.03) * 3.1;
  float cR = poolCaustics(causticPos + vec2(0.018, 0.010), u_flowTime * 0.82);
  float cG = poolCaustics(causticPos, u_flowTime * 0.82);
  float cB = poolCaustics(causticPos - vec2(0.018, 0.010), u_flowTime * 0.82);

  vec3 causticLight = vec3(cR * 0.96, cG * 1.02, cB * 1.05);
  float sunZone = 0.62 + 0.38 * smoothstep(0.0, 1.0, uv.x * 0.45 + uv.y * 0.75);
  vec3 col = poolFloor + causticLight * (0.28 * sunZone);

  // === 3. 真实水波波峰的阳光透镜聚光环 + 清脆玻璃水面高光 ===
  // 波峰像凸透镜一样在池底瓷砖上聚焦出一道随波移动的清亮阳光环
  float lensCrest = clamp(hC.y * 16.0, 0.0, 0.45);
  col += vec3(0.85, 0.97, 1.0) * lensCrest;

  vec2 sunDir2D = normalize(vec2(0.58, 0.72));
  vec3 normal = normalize(vec3(-grad * 1.75, 1.0));
  vec3 lightDir = normalize(vec3(sunDir2D, 0.95));
  vec3 halfVec = normalize(lightDir + vec3(0.0, 0.0, 1.0));

  float spec = pow(max(dot(normal, halfVec), 0.0), 40.0);
  float slope = dot(grad, sunDir2D);
  float rimLight = clamp(slope, 0.0, 1.0);
  float rimShade = clamp(-slope, 0.0, 1.0);

  col += vec3(1.0, 1.0, 1.0) * (rimLight * 0.34 + spec * 0.42);
  col -= vec3(0.08, 0.22, 0.32) * rimShade * 0.20;

  // CSS sunlight veil above the water, in the same bottom-left coordinates.
  col = clamp(col, 0.0, 1.0);
  float blue = length((uv - vec2(0.22, 0.04)) / vec2(0.75, 0.45));
  col = mix(col, vec3(14.0, 165.0, 233.0) / 255.0, 0.14 * max(0.0, 1.0 - blue / 0.7));
  float sun = length((uv - vec2(0.80, 0.90)) / vec2(0.68, 0.48));
  vec4 veil = mix(vec4(0.56), vec4(vec3(224.0, 248.0, 255.0) / 255.0, 1.0) * 0.16,
                  min(1.0, sun / 0.44));
  veil *= clamp((0.72 - sun) / 0.28, 0.0, 1.0);
  fragColor = vec4(col * (1.0 - veil.a) + veil.rgb, 1.0);
}
