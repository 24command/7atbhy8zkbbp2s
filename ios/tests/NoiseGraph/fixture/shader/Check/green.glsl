uniform vec4 touchPoints[32]; uniform int touchCount; uniform float factor; void main(){gl_FragColor=vec4(0.9,touchCount>0?factor*touchPoints[touchCount-1].x:0.,0.,1.);}
