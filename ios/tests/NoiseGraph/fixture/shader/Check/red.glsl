varying vec2 uv; uniform sampler2D blockMask; void main(){gl_FragColor=vec4(texture2D(blockMask,uv).r,0.9,1.,1.);}
