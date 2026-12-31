// Blurs the game picture behind the AGC window
texture screenTex;
float2 uvPos;    // window position on screen (0..1)
float2 uvSize;   // window size on screen (0..1)
float2 sizePx;   // window size in pixels
float2 blurStep;

sampler screenSampler = sampler_state
{
    Texture = <screenTex>;
    MinFilter = Linear;
    MagFilter = Linear;
    AddressU = Clamp;
    AddressV = Clamp;
};

float4 BlurPS(float2 uv : TEXCOORD0) : COLOR0
{
    // same cut corners as the page (top right and bottom left)
    float2 p = uv * sizePx;
    clip(sizePx.x - p.x + p.y - 18);
    clip(p.x + sizePx.y - p.y - 18);

    float2 c = uvPos + uv * uvSize;
    float2 s = blurStep;
    float3 col = tex2D(screenSampler, c).rgb * 2;
    col += tex2D(screenSampler, c + float2( s.x, 0)).rgb;
    col += tex2D(screenSampler, c + float2(-s.x, 0)).rgb;
    col += tex2D(screenSampler, c + float2(0,  s.y)).rgb;
    col += tex2D(screenSampler, c + float2(0, -s.y)).rgb;
    col += tex2D(screenSampler, c + float2( s.x,  s.y) * 1.7).rgb;
    col += tex2D(screenSampler, c + float2(-s.x,  s.y) * 1.7).rgb;
    col += tex2D(screenSampler, c + float2( s.x, -s.y) * 1.7).rgb;
    col += tex2D(screenSampler, c + float2(-s.x, -s.y) * 1.7).rgb;
    return float4(col / 10, 1);
}

technique blur
{
    pass p0
    {
        PixelShader = compile ps_2_0 BlurPS();
    }
}
