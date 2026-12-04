#include "HdrColor.hlsli"
Texture2D<float4> rgb : register(t0);
RWTexture2D<float> yPlane : register(u0);
RWTexture2D<float2> uvPlane : register(u1);
cbuffer Constants : register(b0) {
    uint width; uint height; uint2 reserved;
    uint sourceWidth; uint sourceHeight; uint2 padding;
};
// reserved.x:
//   0 = 8-bit SDR (NV12)
//   1 = 10-bit HDR scRGB -> PQ (P010, BT.2020)
//   2 = 10-bit HDR passthrough (P010, BT.2020)
//   3 = 10-bit SDR (P010, BT.709/BT.601/BT.2020)
// reserved.y = output dither step in coded units (asfloat).
// padding.x: bits 0..1 matrix override (0=auto, 1=BT.709, 2=BT.601, 3=BT.2020),
//            bit 2 (4) = full range (0..255 / 0..1023).
float3 convert(float3 c) {
    const bool tenBit = reserved.x != 0;
    const bool hdr = reserved.x == 1 || reserved.x == 2;
    const uint matrixOverride = padding.x & 3u;
    const uint matrix = matrixOverride ? matrixOverride : (hdr ? 3u : 1u);
    const bool fullRange = (padding.x & 4u) != 0u;
    float kr = 0.2126, kg = 0.7152, kb = 0.0722; // BT.709
    if (matrix == 2u) { kr = 0.299; kg = 0.587; kb = 0.114; }       // BT.601
    else if (matrix == 3u) { kr = 0.2627; kg = 0.6780; kb = 0.0593; } // BT.2020
    const float y = dot(c, float3(kr, kg, kb));
    const float cb = (c.b - y) / (2.0 * (1.0 - kb));
    const float cr = (c.r - y) / (2.0 * (1.0 - kr));
    if (tenBit) {
        const float3 code = fullRange
            ? clamp(float3(1023.0 * y, 512.0 + 1023.0 * cb, 512.0 + 1023.0 * cr), 0.0, 1023.0)
            : clamp(float3(64.0 + 876.0 * y, 512.0 + 896.0 * cb, 512.0 + 896.0 * cr), 64.0, 940.0 + float3(0.0, 20.0, 20.0));
        return round(code) * 64.0 / 65535.0;
    }
    if (fullRange) {
        return saturate(float3(y, 128.0 / 255.0 + cb, 128.0 / 255.0 + cr));
    }
    return float3((16.0 + 219.0 * y) / 255.0, (128.0 + 224.0 * cb) / 255.0, (128.0 + 224.0 * cr) / 255.0);
}
float3 inputColor(uint2 p){float3 c=rgb[p].rgb;return reserved.x==1?HdrEncodePq(c):saturate(c);}
[numthreads(16,16,1)]
void main(uint3 id:SV_DispatchThreadID){
    if(id.x>=width||id.y>=height)return;
    // Export leaves the source extent zero and supplies an even-sized texture.
    const uint2 last = uint2(sourceWidth ? sourceWidth : width,
                             sourceHeight ? sourceHeight : height) - 1u;
    const uint2 pixel = min(id.xy, last);
    const float ditherStep=asfloat(reserved.y);
    const float3 color = inputColor(pixel);
    yPlane[id.xy]=convert(color).x+OutputDither(pixel,ditherStep);
    if((id.x&1)==0&&(id.y&1)==0){
        const float3 c = (color + inputColor(min(pixel + uint2(1,0), last)) +
            inputColor(min(pixel + uint2(0,1), last)) +
            inputColor(min(pixel + uint2(1,1), last))) * 0.25;
        uvPlane[id.xy/2]=convert(saturate(c)).yz+OutputDither(id.xy/2,ditherStep);
    }
}
