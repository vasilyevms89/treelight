"""
Проверка простой калибровки на синтетической ёлке (как test/calib_math_test.dart).
  python check.py
"""
import math, random
import calib_simple as simple
W,H=360,480; fov=math.radians(60)
def make_tree(n,rng):
    # спираль по конусу; лампы на проводе через равные расстояния (как у настоящей гирлянды)
    dense=[]
    for j in range(4001):
        t=j/4000; y=0.1+t*1.8*0.92; a=math.sqrt(t)*9*2*math.pi
        dense.append((y,a))
    pts=[]
    for y,a in dense:
        r=0.6*(1-y/1.8); pts.append((r*math.sin(a),y,r*math.cos(a)))
    L=[0.0]
    for p,q in zip(pts,pts[1:]): L.append(L[-1]+math.dist(p,q))
    out=[]; k=0
    for i in range(n):
        s=L[-1]*i/(n-1)
        while k<len(L)-2 and L[k+1]<s: k+=1
        p=pts[k]; jit=0.8+0.2*rng.random()
        out.append((p[0]*jit,p[1],p[2]*jit))
    return out
def shoot(tree,az_deg,nominal,rng,mirror=False):
    az=math.radians(az_deg); f=(W/2)/math.tan(fov/2); pts={}
    for i,p in enumerate(tree):
        facing=p[0]*math.sin(az)+p[2]*math.cos(az); r=math.hypot(p[0],p[2])
        if facing< -0.1*r or rng.random()<0.08: continue
        zc=2.6-facing; x=W/2+f*(p[0]*math.cos(az)-p[2]*math.sin(az))/zc; y=H/2-f*(p[1]-0.95)/zc+20
        if mirror: x=W-1-x
        pts[i]=(x+rng.gauss(0,0.5),y+rng.gauss(0,0.5),100)
    return {'angle':nominal,'pts':pts,'w':W,'h':H}
def ang_err(m,tree,views):
    seen=[i for i in range(len(tree)) if any(i in v['pts'] for v in views)]
    best=1e9
    for s in (1,-1):
        e=sorted(abs(math.degrees(math.atan2(math.sin(math.atan2(s*(m[i][0]-128),m[i][2]-128)-math.atan2(tree[i][0],tree[i][2])),math.cos(math.atan2(s*(m[i][0]-128),m[i][2]-128)-math.atan2(tree[i][0],tree[i][2]))))) for i in seen)
        best=min(best,e[len(e)//2])
    return best
def corr(a,b):
    n=len(a); ma=sum(a)/n; mb=sum(b)/n
    s=sum((x-ma)*(y-mb) for x,y in zip(a,b)); sa=sum((x-ma)**2 for x in a); sb=sum((y-mb)**2 for y in b)
    return s/math.sqrt(sa*sb)
def run(angles,seed=1,ang_err_=10,mirror=False,wrong=False,n=256,glare=0):
    rng=random.Random(seed); tree=make_tree(n,rng); views=[]
    for k,a in enumerate(angles):
        real=a+((rng.random()*2-1)*ang_err_ if k else 0)
        if wrong: real=-real
        v=shoot(tree,real,a,rng,mirror)
        # блики: лампа "нашлась" на полу/стене
        for _ in range(glare):
            i=rng.randrange(n); v['pts'][i]=(rng.uniform(0,W),rng.uniform(H*0.85,H),100)
        if glare:
            v['pts']=simple.chain_outliers(v['pts'],n)
        views.append(v)
    m,miss,fl,asp=simple.build_map(views,n)
    return m,fl,tree,views
if __name__ == '__main__':
    for name,kw in [('wall',dict(angles=[-45,0,45])),('room',dict(angles=[0,90,180,270])),('wrong',dict(angles=[0,90,180,270],wrong=True)),('mirror',dict(angles=[0,90,180,270],mirror=True))]:
        res=[]
        for s in range(1,21):
            m,fl,tree,views=run(seed=s,**kw)
            res.append((round(ang_err(m,tree,views),1),fl))
        print(name,'макс угла',max(r[0] for r in res),'медиана',sorted(r[0] for r in res)[10],'обход',sum(r[1] for r in res),'/20')
    res=[]
    for s in range(1,21):
        m,fl,tree,views=run([0],seed=s,ang_err_=0)
        seen=list(views[0]['pts'])
        res.append((round(abs(corr([m[i][0] for i in seen],[tree[i][0] for i in seen])),3),round(corr([m[i][1] for i in seen],[tree[i][1] for i in seen]),3)))
    print('flat мин корр X',min(r[0] for r in res),'мин корр Y',min(r[1] for r in res))
    res=[]
    for s in range(1,21):
        m,fl,tree,views=run([0,90,180,270],seed=s)
        res.append(corr([m[i][1] for i in range(256)],[tree[i][1] for i in range(256)]))
    print('room мин корр Y',round(min(res),3))

    for name,ang in [('flat',[0]),('wall',[-45,0,45]),('room',[0,90,180,270])]:
        res=[]
        for s in range(1,21):
            m,fl,tree,views=run(ang,seed=s,glare=8)
            if len(ang)==1:
                seen=list(views[0]['pts']); res.append(round(abs(corr([m[i][0] for i in seen],[tree[i][0] for i in seen])),3))
            else: res.append(round(ang_err(m,tree,views),1))
        print('блики',name,'худшее',min(res) if len(ang)==1 else max(res))
