# Логотип TreeLight: ёлка ярусами, гирлянда вверх-вниз по конусу, эффект «Спираль» красно-белый.
# Запуск: python make_logo.py (нужен pillow) -> treelight_icon_1024.png
import math
from PIL import Image, ImageDraw, ImageFilter, ImageFont
S=1024
BG1=(12,66,84); BG2=(4,24,34)
RED=(255,50,45); WHITE=(255,250,240)
def bg(size):
    im=Image.new('RGBA',(size,size)); px=im.load()
    for y in range(size):
        for x in range(size):
            d=min(1,math.hypot(x-size*0.5,y-size*0.4)/(size*0.75))
            px[x,y]=tuple(int(BG1[k]*(1-d)+BG2[k]*d) for k in range(3))+(255,)
    m=Image.new('L',(size,size),0); ImageDraw.Draw(m).rounded_rectangle([0,0,size-1,size-1],radius=int(size*0.22),fill=255); im.putalpha(m)
    return im
def glowcomp(base, layer, r):
    g=layer.filter(ImageFilter.GaussianBlur(r)); a=g.split()[3].point(lambda v:min(255,int(v*1.7))); g.putalpha(a)
    return Image.alpha_composite(Image.alpha_composite(base,g),layer)
def star(d,cx,cy,R,col):
    pts=[(cx+(R if k%2==0 else R*0.42)*math.sin(k*math.pi/5), cy-(R if k%2==0 else R*0.42)*math.cos(k*math.pi/5)) for k in range(10)]
    d.polygon(pts,fill=col)
def stripe(x,y,cx,top,bot,period=0.17*S):
    # спираль: полосы под 45° (как эффект «Спираль»): координата вдоль винта = высота + сдвиг по ширине
    u=(bot-y)+(x-cx)*1.0
    return WHITE if int(math.floor(u/period))%2==0 else RED
def variant(kind):
    im=bg(S); cx=S/2; top=S*0.19; bot=S*0.78; half=S*0.33
    sil=Image.new('RGBA',(S,S),(0,0,0,0)); d=ImageDraw.Draw(sil)
    # ствол
    d.rounded_rectangle([cx-S*0.045,bot-S*0.01,cx+S*0.045,bot+S*0.09],radius=S*0.012,fill=(110,66,38,255))
    green=(22,120,70,255); green2=(16,96,56,255)
    if kind=='tiers':
        tiers=[(0.00,0.42,0.48),(0.28,0.72,0.75),(0.55,1.0,1.0)]   # (верх, низ, ширина) в долях
        for k,(t0,t1,w) in enumerate(tiers):
            y0=top+(bot-top)*t0; y1=top+(bot-top)*t1; hw=half*w
            d.polygon([(cx,y0),(cx+hw,y1),(cx-hw,y1)],fill=green if k%2==0 else green2)
    else:
        d.polygon([(cx,top),(cx+half,bot),(cx-half,bot)],fill=green)
    im=Image.alpha_composite(im,sil)
    L=Image.new('RGBA',(S,S),(0,0,0,0)); dl=ImageDraw.Draw(L)
    rad=S*0.019
    if kind=='rows':     # лампы рядами по конусу, цвет - спираль
        rows=9
        for r in range(rows):
            y=bot-S*0.03-(bot-top-S*0.10)*r/(rows-1)
            hw=half*(y-top)/(bot-top)*0.86
            n=max(1,int(2*hw/(S*0.052)))
            for j in range(n+1):
                x=cx-hw+2*hw*j/max(1,n)
                c=stripe(x,y,cx,top,bot); dl.ellipse([x-rad,y-rad,x+rad,y+rad],fill=c+(255,))
    else:                # лампы вдоль полос спирали (гирлянда винтом)
        turns=5
        for i in range(260):
            t=i/259; y=bot-S*0.03-(bot-top-S*0.08)*t
            hw=half*(y-top)/(bot-top)*0.88
            ang=t*turns*2*math.pi
            x=cx+hw*math.sin(ang)
            if math.cos(ang)<-0.15: continue      # сзади ёлки - не видно
            if i%2: continue
            c=stripe(x,y,cx,top,bot)
            dl.ellipse([x-rad,y-rad,x+rad,y+rad],fill=c+(255,))
    ds=ImageDraw.Draw(L); star(ds,cx,top-S*0.02,S*0.07,(255,212,100,255))
    im=glowcomp(im,L,S*0.018)
    return im
import math
from PIL import Image, ImageDraw, ImageFont
S=S
def make(passes=24, dot=0.0105, per=15, period=0.20):
    im=bg(S); cx=S/2; top=S*0.19; bot=S*0.78; half=S*0.33
    tiers=[(0.00,0.42,0.48),(0.28,0.72,0.75),(0.55,1.0,1.0)]
    sil=Image.new('RGBA',(S,S),(0,0,0,0)); d=ImageDraw.Draw(sil)
    d.rounded_rectangle([cx-S*0.045,bot-S*0.01,cx+S*0.045,bot+S*0.09],radius=S*0.012,fill=(110,66,38,255))
    for k,(t0,t1,w) in enumerate(tiers):
        y0=top+(bot-top)*t0; y1=top+(bot-top)*t1; hw=half*w
        d.polygon([(cx,y0),(cx+hw,y1),(cx-hw,y1)],fill=(22,120,70,255) if k%2==0 else (16,96,56,255))
    im=Image.alpha_composite(im,sil)
    L=Image.new('RGBA',(S,S),(0,0,0,0)); dl=ImageDraw.Draw(L); rad=S*dot
    apex=top+S*0.02; base=bot-S*0.02; R=half*0.97
    # гирлянда вверх-вниз по конусу: проходы от основания к макушке, сходятся наверху;
    # видна передняя половина (по кругу - passes проходов), лампы через равный шаг по высоте
    placed=[]
    for p in range(passes):
        th=(p+0.5)/passes*2*math.pi - math.pi
        if math.cos(th) < 0.05: continue          # сзади ёлки
        for j in range(per):
            t=j/(per-1)                            # 0 низ .. 1 верх
            if t>0.94: continue
            y=base-(base-apex)*t
            r=R*(1-t)
            x=cx+r*math.sin(th)
            # спираль: полосы под 45° по поверхности (высота + длина дуги)
            u=(base-y)+r*th*0.9
            c=WHITE if int(math.floor(u/(period*S)))%2==0 else RED
            # к макушке проходы сходятся: лампы ближе друг к другу, но не налезают
            if any((x-a)**2+(y-b)**2 < (rad*2.6)**2 for a,b in placed): continue
            placed.append((x,y))
            dl.ellipse([x-rad,y-rad,x+rad,y+rad],fill=c+(255,))
    star(ImageDraw.Draw(L),cx,top-S*0.02,S*0.07,(255,212,100,255))
    return glowcomp(im,L,S*0.013)
if __name__=='__main__':
    # значок 1024x1024 (скруглённый, с фоном) - для README и как исходник значков приложения
    make().save('treelight_icon_1024.png')
