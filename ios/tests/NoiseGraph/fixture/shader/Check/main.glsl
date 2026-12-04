varying vec2 uv; uniform sampler2D screenTexture; uniform sampler2D packedRT;
void main(){vec4 p=texture2D(packedRT,uv);gl_FragColor=vec4(texture2D(screenTexture,uv).b,p.r,p.g,p.a);}
