from pathlib import Path
import json
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont
from scipy.ndimage import distance_transform_edt

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "Resources/Assets.xcassets"
BASE = ASSETS / "AppIcon.appiconset"
FONT = os.environ.get("ICON_FONT", "/usr/share/fonts/truetype/artifacts/inter/Inter_700Bold.ttf")
REGULAR = os.environ.get("ICON_REGULAR_FONT", "/usr/share/fonts/truetype/artifacts/inter/Inter_400Regular.ttf")
N=1024
# background dark / mid / bright, glass tint, dark-on-light mark, surface motif
styles=[
 ("Ink", "Чернила", "020305","18202C","6D8EA1","D0E5F1",False,"ink"),
 ("Graphite", "Призма", "20043B","8E0AD4","FF55BE","D4BCFF",False,"prism"),
 ("Pearl", "Фуксия", "50032B","D00086","FF81D3","F9ADD7",False,"fuchsia"),
 ("Ocean", "Кобальт", "031B6D","0046E8","22A7FF","94D1FF",False,"ocean"),
 ("Sky", "Лазурь", "00516D","00ADC3","93FFEF","A3F6FF",True,"sky"),
 ("Mint", "Изумруд", "022D12","009F49","74FF94","A5FFD1",True,"mint"),
 ("Lime", "Лайм", "315000","8CD900","F1FF5E","E3FF9F",True,"lime"),
 ("Coral", "Рубин", "50000F","BA0024","FF455A","FFB5A9",False,"coral"),
 ("Sunset", "Закат", "651400","FF6300","FFB431","FFE3A6",False,"sunset"),
 ("Midnight", "Космос", "05051D","192251","724ECA","C2CCFF",False,"stars"),
 ("Gold", "Золото", "261700","976300","FFDF45","FFE3A1",False,"gold"),
]
Y,X=np.mgrid[0:N,0:N].astype(np.float32);X/=N;Y/=N
def rgb(s):return np.array(tuple(bytes.fromhex(s)),dtype=np.float32)
def glow(cx,cy,sx,sy):return np.exp(-.5*(((X-cx)/sx)**2+((Y-cy)/sy)**2))
def blend(a,b,t):return a*(1-t[...,None])+b*t[...,None]
def rgba_field(field,mask=None):
    im=Image.fromarray(np.clip(field,0,255).astype(np.uint8),"RGB").convert("RGBA")
    if mask is not None: im.putalpha(mask)
    return im
def overlay(im, color, mask):
    layer=Image.new("RGBA",im.size,color);layer.putalpha(mask);return Image.alpha_composite(im,layer)
def rounded(draw,xy,r,fill=None,outline=None,width=1):draw.rounded_rectangle(xy,radius=r,fill=fill,outline=outline,width=width)
def stroke(draw,pts,color,w):
    draw.line(pts,fill=color,width=w,joint="curve")
    for x,y in pts:draw.ellipse((x-w/2,y-w/2,x+w/2,y+w/2),fill=color)
def cubic(start,p1,p2,end):
    return [((1-t)**3*start[0]+3*(1-t)**2*t*p1[0]+3*(1-t)*t*t*p2[0]+t**3*end[0],
             (1-t)**3*start[1]+3*(1-t)**2*t*p1[1]+3*(1-t)*t*t*p2[1]+t**3*end[1])
            for t in np.linspace(0,1,40)]

def original_bubble_mask():
    # Fixed, same proportions for every variant; curve coordinates correspond
    # to the reference symbol on its 1024px canvas.
    points=[(321,205),(706,205)]
    points+=cubic((706,205),(788,205),(855,271),(855,353))
    points.append((855,585))
    points+=cubic((855,585),(855,669),(787,737),(705,737))
    points.append((396,737))
    points+=cubic((396,737),(344,772),(273,816),(239,838))
    points+=cubic((239,838),(223,848),(216,839),(222,821))
    points.append((246,711))
    points+=cubic((246,711),(199,682),(171,637),(171,585))
    points.append((171,354))
    points+=cubic((171,354),(171,272),(238,205),(321,205))
    mask=Image.new("L",(N*2,N*2))
    ImageDraw.Draw(mask).polygon([(round(x*2),round(y*2)) for x,y in points],fill=255)
    return mask.resize((N,N),Image.Resampling.LANCZOS)

BUBBLE=original_bubble_mask()
WALL=distance_transform_edt(np.asarray(BUBBLE)>127).astype(np.float32)/N

def make(style):
    ident,title,low,mid,bright,tint,light,motif=style
    a,b,c=rgb(low),rgb(mid),rgb(bright); tint_rgb=rgb(tint)
    # A common optical material: dark core, luminous rounded bevel, two
    # broad coloured reflections, frosted bubble and a recessed glass disc.
    qx=np.abs(X-.5)-(.497-.222)
    qy=np.abs(Y-.5)-(.497-.222)
    sdf=np.sqrt(np.maximum(qx,0)**2+np.maximum(qy,0)**2)+np.minimum(np.maximum(qx,qy),0)-.222
    depth=np.maximum(-sdf,0)
    darkcore=a*(.62 if not light else .76)
    field=blend(darkcore,b,np.clip(.15+.62*glow(.17,.08,.37,.34)+.68*glow(.86,.9,.39,.36),0,1))
    field=blend(field,c,np.clip(.99*glow(.96,.92,.29,.35)+.84*glow(.12,.02,.34,.28),0,1))
    if motif=="prism":
        field=blend(field,rgb("03E0D9"),glow(.98,.83,.32,.39)*.95)
        field=blend(field,rgb("FF3D95"),glow(.09,.05,.28,.25)*.94)
        field=blend(field,rgb("FFAD31"),glow(-.03,.91,.32,.30)*.78)
    elif motif=="stars":
        field=blend(field,rgb("694DE7"),glow(.92,.95,.30,.33)*.52)
        field=blend(field,rgb("AD3474"),glow(.04,.02,.25,.24)*.50)
    elif motif=="sunset":
        field=blend(field,rgb("DB1733"),glow(.01,.92,.31,.38)*.80)
    inner=np.exp(-depth/.053)*np.clip(.15+.36*glow(.08,.04,.6,.4)+.42*glow(.94,.95,.5,.5),0,.84)
    field=blend(field,c,inner)
    edge=np.exp(-np.abs(sdf)/.0026)*(.56+.27*glow(.19,.06,.45,.40))
    field=blend(field,blend(c,rgb("FFFFFF"),np.array(.53)),edge)
    outer=np.clip(sdf*65,0,1)
    field=blend(field,darkcore*.44,outer)
    field+=np.random.default_rng(len(ident)*671).normal(0,.38,(N,N,1))
    im=rgba_field(field)

    details=Image.new("RGBA",(N,N));d=ImageDraw.Draw(details)
    if motif=="stars":
        rng=np.random.default_rng(700)
        for i in range(55):
            x,y=rng.integers(35,989,2);r=int(rng.choice([1,1,2,2,3]))
            d.ellipse((x-r,y-r,x+r,y+r),fill=(220,235,255,int(rng.integers(22,70))))
    elif motif=="graphite":
        for x in range(-N,2*N,25):d.line((x,0,x+N,N),fill=(220,230,247,7),width=1)
    im=Image.alpha_composite(im,details)

    bubble=BUBBLE
    # Soft coloured halo and lifted shadow under the glass.
    halo=bubble.filter(ImageFilter.GaussianBlur(49)).point(lambda v:int(v*.40))
    im=overlay(im,tuple(c.astype(int)),halo)
    shadow=Image.new("L",(N,N));shadow.paste(bubble,(0,42))
    shadow=shadow.filter(ImageFilter.GaussianBlur(35)).point(lambda v:int(v*.66))
    im=overlay(im,tuple((a*.28).astype(int)),shadow)

    wall=WALL
    white=rgb("FEFDFF")
    # A single clear frosted material, only mildly influenced by the
    # background. The disc is a separate, neutral lavender-blue optical part.
    glassTone=blend(rgb("C4C8F2"),tint_rgb,np.array(.20))
    t=np.clip((Y-.20)/.60,0,1)
    body=blend(white,glassTone,np.clip(t*.75+.26*glow(.51,.48,.20,.17),0,.86))
    # White enamel around the perimeter, blue/colored refraction at depth.
    refraction=glow(.56,.58,.22,.16)*.46
    body=blend(body,blend(rgb("858BD5"),tint_rgb,np.array(.18)),refraction)
    bevel=np.exp(-wall/.027)*np.clip(.54+.32*glow(.44,.15,.55,.22)+.12*glow(.06,.65,.30,.45),0,.97)
    body=blend(body,white,bevel)
    body=blend(body,white,glow(.32,.29,.40,.08)*.42)
    im=Image.alpha_composite(im,rgba_field(body,bubble))

    # Recessed rounded code medallion, with a luminous ring of consistent thickness.
    # Original ring is a horizontal oval; its measured outer bounds are
    # x=311..721, y=284..665, with the glass inset x=355..677, y=326..623.
    ringCenter=(516/N,474.5/N)
    ellipseRadius=np.sqrt(((X-ringCenter[0])/(161/N))**2+((Y-ringCenter[1])/(149/N))**2)
    disc=Image.new("L",(N,N));dd=ImageDraw.Draw(disc)
    dd.ellipse((311,284,721,665),fill=255)
    coloredShadow=Image.new("L",(N,N));coloredShadow.paste(disc,(7,20))
    coloredShadow=coloredShadow.filter(ImageFilter.GaussianBlur(29)).point(lambda v:int(v*.57))
    im=overlay(im,(72,76,164),coloredShadow)
    outerGlow=disc.filter(ImageFilter.GaussianBlur(12)).point(lambda v:int(v*.40))
    im=overlay(im,(194,200,255),outerGlow)
    ringTint=white
    ringField=blend(ringTint,rgb("DFE4FF"),np.clip((Y-.29)/.42,0,1)*.64)
    ringField=blend(ringField,white,glow(.43,.27,.27,.10)*.55)
    ringField=blend(ringField,tint_rgb,glow(.65,.65,.20,.12)*.15)
    im=Image.alpha_composite(im,rgba_field(ringField,disc))
    inset=Image.new("L",(N,N));ind=ImageDraw.Draw(inset)
    ind.ellipse((355,326,677,623),fill=255)
    # Lavender optical glass retains its own brightness and material; the
    # adjacent coloured surface creates a visible, gradient reflection in it.
    innerBase=rgb("6069AD")
    diskField=blend(innerBase,rgb("A6ADE6"),np.clip(glow(.49,.385,.19,.12)*.84+.13,0,1))
    diskField=blend(diskField,rgb("D4DAFF"),glow(.535,.35,.14,.065)*.43)
    diskField=blend(diskField,rgb("727BD2"),glow(.56,.55,.19,.12)*.39)
    reflected=blend(b,c,np.array(.44))
    diskField=blend(diskField,reflected,glow(.60,.555,.17,.14)*.48)
    diskField=blend(diskField,tint_rgb,glow(.405,.365,.14,.075)*.23)
    innerShade=np.exp(-np.maximum(1-ellipseRadius,0)/.17)*np.clip(.21+.15*glow(.52,.60,.18,.10),0,.42)
    diskField=blend(diskField,blend(rgb("4D528C"),a,np.array(.22)),innerShade)
    diskField=blend(diskField,white,glow(.46,.354,.14,.05)*.19)
    im=Image.alpha_composite(im,rgba_field(diskField,inset))
    ink=tuple(ringTint.astype(int))+(255,)
    glyphShadow=Image.new("RGBA",(N,N));gs=ImageDraw.Draw(glyphShadow)
    stroke(gs,[(455,441),(412,478),(457,516)],(0,0,0,90),28)
    stroke(gs,[(584,441),(631,479),(583,518)],(0,0,0,90),28)
    stroke(gs,[(549,418),(498,541)],(0,0,0,90),28)
    im=Image.alpha_composite(im,glyphShadow.filter(ImageFilter.GaussianBlur(3)))
    g=ImageDraw.Draw(im)
    stroke(g,[(455,438),(412,475),(457,513)],ink,28)
    stroke(g,[(584,438),(631,476),(583,515)],ink,28)
    stroke(g,[(549,415),(498,538)],ink,28)
    return im.convert("RGB")
def imageset(ident,icon):
    folder=ASSETS/("icon-preview-"+ident.lower()+".imageset");folder.mkdir(exist_ok=True)
    icon.resize((240,240),Image.Resampling.LANCZOS).save(folder/"preview.png",optimize=True)
    (folder/"Contents.json").write_text(json.dumps({"images":[{"filename":"preview.png","idiom":"universal"}],"info":{"author":"xcode","version":1}},indent=2)+"\n")
def appicon(ident,icon):
    folder=ASSETS/("AppIcon"+ident+".appiconset");folder.mkdir(exist_ok=True)
    contents=json.loads((BASE/"Contents.json").read_text())
    for entry in contents["images"]:
        size=round(float(entry["size"].split("x")[0])*int(entry["scale"].rstrip("x")))
        icon.resize((size,size),Image.Resampling.LANCZOS).save(folder/entry["filename"],optimize=True)
    (folder/"Contents.json").write_text(json.dumps(contents,indent=2)+"\n")
if __name__=="__main__":
    original=Image.open(BASE/"AppIcon-1024.png").convert("RGB")
    imageset("Standard",original)
    icons=[("Основная",original)]
    for style in styles:
        icon=make(style);appicon(style[0],icon);imageset(style[0],icon);icons.append((style[1],icon))
    sheet=Image.new("RGB",(1080,1470),"#101215");d=ImageDraw.Draw(sheet)
    bold=ImageFont.truetype(FONT,42);tiny=ImageFont.truetype(REGULAR,25);name=ImageFont.truetype(FONT,26)
    d.text((40,32),"OPENED CHAT",font=bold,fill="#F3F4F7")
    d.text((41,88),"ИКОНКИ ПРИЛОЖЕНИЯ   /   12 ВАРИАНТОВ",font=tiny,fill="#9BA4AD")
    crop=Image.new("L",(280,280));ImageDraw.Draw(crop).rounded_rectangle((0,0,279,279),radius=63,fill=255)
    for i,(label,icon) in enumerate(icons):
        x=63+(i%3)*330;y=146+(i//3)*327
        d.rounded_rectangle((x-1,y-1,x+280,y+280),radius=63,outline="#6AEBB9" if i==0 else "#32343A",width=2)
        sheet.paste(icon.resize((280,280),Image.Resampling.LANCZOS),(x,y),crop)
        d.text((x+140,y+295),label,font=name,fill="#E2E6EA",anchor="mt")
    sheet.save(Path(os.environ.get("ICON_PREVIEW","/tmp/OpenedChat-Icons.png")),optimize=True)
