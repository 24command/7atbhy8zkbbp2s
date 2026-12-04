varying vec2 uv; uniform sampler2D saved; uniform sampler2D screenTexture; void main(){vec4 c=texture2D(saved,uv);gl_FragColor=vec4(c.r+1./255.,texture2D(screenTexture,uv).g,c.ba);}
