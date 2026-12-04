varying vec2 uv;
uniform sampler2D screenTexture;
uniform sampler2D blockMask;
uniform float secondLayer;
uniform float time;
uniform vec4 touchPoints[32];
void main() {
    vec4 c = texture2D(screenTexture, uv);
    if (texture2D(blockMask, uv).r > 0.0) {
        float stepByte = floor(2.0*time) + (touchPoints[0].x-0.25)*16.0;
        if (secondLayer < 0.5) c.rgb = vec3(c.b + (11.0 + stepByte) / 255.0, c.g, c.r);
        else c.rgb = vec3(c.g, c.r, c.b + stepByte / 255.0);
    }
    gl_FragColor = c;
}
