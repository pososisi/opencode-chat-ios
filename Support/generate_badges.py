from pathlib import Path
import json
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "Resources/Assets.xcassets"
FONT = os.environ.get("BADGE_FONT", "/usr/share/fonts/truetype/artifacts/inter/Inter_700Bold.ttf")
REGULAR = os.environ.get("BADGE_REGULAR_FONT", "/usr/share/fonts/truetype/artifacts/inter/Inter_400Regular.ttf")
W, H = 1000, 200

def rgb(s):
    return np.array(tuple(bytes.fromhex(s)), dtype=float)

specs = [
    ("aurora", "Аврора", "AURORA", "063A42", "126E76", "1EAA8A", "D3FFF1", "A9F5E3", "aurora"),
    ("sunset", "Закат", "SUNSET", "A72D52", "ED554A", "FFAD42", "FFF8EE", "FFE0BD", "sunset"),
    ("amethyst", "Аметист", "AMETHYST", "241347", "5634B7", "AA49E9", "F9F5FF", "D2AEFF", "amethyst"),
    ("midnight", "Полночь", "MIDNIGHT", "040912", "101E3D", "294A82", "F5F9FF", "88B8FF", "stars"),
    ("gold", "Золото", "GOLD", "160F09", "49300F", "875C21", "FFE29C", "F2BD60", "gold"),
    ("graphite", "Графит", "GRAPHITE", "0A0D12", "282C34", "5D626D", "F4F6F9", "BBC3D0", "graphite"),
    ("ice", "Лёд", "ICE", "B6C8E2", "DCECF6", "FFFFFF", "233F61", "FAFDFF", "ice"),
    ("ocean", "Океан", "OCEAN", "07224E", "0F4BA8", "288AE5", "F2FAFF", "A6E1FF", "ocean"),
    ("ruby", "Рубин", "RUBY", "2C0616", "8A1642", "D84966", "FFF0F3", "FF9BAA", "ruby"),
    ("matrix", "Матрица", "MATRIX", "061711", "123B24", "34782A", "D6FF93", "A9ED71", "matrix"),
]
Y, X = np.mgrid[0:H, 0:W].astype(float)
X /= W
Y /= H

def glow(x,y,cx,cy,sx,sy):
    return np.exp(-(((x-cx)/sx)**2+((y-cy)/sy)**2)*0.5)

def font(path, size):
    return ImageFont.truetype(path, size)

def draw_mark(draw, x, y, ink):
    # Simplified, original chat/code mark, related to the app icon.
    stroke = 7
    draw.rounded_rectangle((x, y, x+107, y+90), radius=28, outline=ink, width=stroke)
    draw.line([(x+25,y+86),(x+14,y+106),(x+46,y+88)], fill=ink, width=stroke, joint="curve")
    draw.line([(x+39,y+30),(x+26,y+46),(x+39,y+61)],fill=ink,width=7,joint="curve")
    draw.line([(x+67,y+30),(x+80,y+46),(x+67,y+61)],fill=ink,width=7,joint="curve")
    draw.line([(x+58,y+25),(x+48,y+66)],fill=ink,width=7)

def make_badge(spec):
    ident, ru, title, low, mid, high, ink_hex, rim_hex, motif = spec
    a,b,c = rgb(low),rgb(mid),rgb(high)
    t=np.clip(X*.72+(1-Y)*.24,0,1)
    field=a[None,None,:]*(1-t[...,None])+b[None,None,:]*t[...,None]
    strength=glow(X,Y,.86,.04,.33,.75)*(.62 if motif!="stars" else .47)
    if motif=="aurora":
        strength=glow(X,Y,.83,.07,.42,.65)*.75
    elif motif=="sunset":
        strength=glow(X,Y,.96,-.23,.50,1.0)*.80
    elif motif=="gold":
        strength=glow(X,Y,.76,.13,.54,.8)*.38
    elif motif=="amethyst":
        strength=glow(X,Y,.90,.16,.39,.66)*.68
    elif motif=="graphite":
        strength=glow(X,Y,.75,-.2,.43,.65)*.45
    elif motif=="ice":
        strength=glow(X,Y,.60,-.28,.70,.60)*.72
    elif motif=="ocean":
        strength=glow(X,Y,.99,.06,.40,.75)*.78
    elif motif=="ruby":
        strength=glow(X,Y,.92,-.06,.48,.65)*.72
    elif motif=="matrix":
        strength=glow(X,Y,.85,.12,.25,.52)*.48
    field=field*(1-strength[...,None])+c[None,None,:]*strength[...,None]
    shine=np.clip(glow(X,Y,.38,-.19,.61,.3)*.15,0,.15)
    field=field*(1-shine[...,None])+rgb("FFFFFF")[None,None,:]*shine[...,None]
    dark=glow(X,Y,.5,1.28,.73,.38)*.19
    field*=1-dark[...,None]
    rng=np.random.default_rng(4242+len(ident))
    field=np.clip(field+rng.normal(0,.6,(H,W,1)),0,255)
    im=Image.fromarray(field.astype("uint8"),"RGB").convert("RGBA")
    detail=Image.new("RGBA",(W,H));d=ImageDraw.Draw(detail)
    random.seed(731+len(ident))
    if motif=="stars":
        for _ in range(44):
            x=random.randrange(40,960); y=random.randrange(12,188)
            if 148<x<870 and 44<y<160: continue
            r=random.choice([1,1,2,2,3])
            d.ellipse((x-r,y-r,x+r,y+r),fill=(189,217,255,random.randrange(45,145)))
        for x,y in [(113,44),(904,143),(850,28)]:
            d.line((x-6,y,x+6,y),fill=(190,222,255,170),width=2)
            d.line((x,y-6,x,y+6),fill=(190,222,255,170),width=2)
    elif motif=="gold":
        d.arc((30,-14,968,236),190,341,fill=(255,219,145,57),width=4)
        d.arc((120,21,1010,258),8,118,fill=(255,221,141,33),width=3)
    elif motif=="graphite":
        for x in range(-210,1050,22):
            d.line((x,0,x+200,200),fill=(180,192,210,14),width=1)
        d.line((88,33,909,33),fill=(238,244,252,30),width=2)
    elif motif=="ice":
        d.polygon([(25,16),(390,12),(200,110),(44,164)],fill=(255,255,255,33))
        d.polygon([(790,9),(1000,43),(890,176),(640,190)],fill=(255,255,255,39))
        d.line((30,134,248,25,401,25),fill=(255,255,255,60),width=3)
        d.line((655,180,860,35,980,30),fill=(255,255,255,70),width=3)
    elif motif=="ocean":
        for offset in (-11, 0, 11, 23):
            line=[(x, int(161+offset+17*np.sin(x/155))) for x in range(0,W,6)]
            d.line(line,fill=(139,222,255,43),width=2)
        for offset in (0,12):
            line=[(x, int(32+offset+18*np.sin(x/210+1.6))) for x in range(0,W,7)]
            d.line(line,fill=(165,233,255,31),width=2)
    elif motif=="ruby":
        d.polygon([(150,0),(322,0),(110,200),(0,200)],fill=(255,142,176,16))
        d.polygon([(774,0),(960,0),(747,200),(620,200)],fill=(255,172,173,25))
        d.line((705,194,914,7),fill=(255,184,174,45),width=3)
        d.line((118,194,313,7),fill=(255,184,174,33),width=2)
    elif motif=="matrix":
        for x in range(45,960,29):
            for y in (18,35,164,182):
                if random.random()>0.62:
                    d.rectangle((x,y,x+2,y+8),fill=(168,255,117,random.randrange(30,90)))
        for points in [[(28,69),(88,69),(111,38),(186,38)],[(972,143),(928,143),(903,164),(833,164)]]:
            d.line(points,fill=(158,243,102,66),width=3,joint="curve")
            x,y=points[-1];d.ellipse((x-3,y-3,x+3,y+3),outline=(170,255,115,90),width=2)
    else:
        d.arc((-150,-105,1050,200),13,165,fill=tuple(rgb(rim_hex).astype(int))+(29,),width=3)
        d.arc((10,45,1160,330),204,342,fill=tuple(rgb(rim_hex).astype(int))+(20,),width=3)
    im=Image.alpha_composite(im,detail)
    border=Image.new("RGBA",(W,H));bd=ImageDraw.Draw(border)
    bd.rounded_rectangle((2,2,W-3,H-3),radius=98,outline=tuple(rgb(rim_hex).astype(int))+(100,),width=3)
    bd.arc((2,2,200,198),95,263,fill=(255,255,255,40),width=3)
    im=Image.alpha_composite(im,border)
    ink=tuple(rgb(ink_hex).astype(int))+(255,)
    text="OPENED CHAT"
    f=font(FONT,107)
    pen=ImageDraw.Draw(im)
    while pen.textlength(text,font=f)>740:
        f=font(FONT,f.size-1)
    tw=pen.textlength(text,font=f)
    total=107+24+tw
    x=int((W-total)/2)
    bbox=pen.textbbox((0,0),text,font=f)
    ty=(H-(bbox[3]-bbox[1]))/2-bbox[1]-1
    shadow=Image.new("RGBA",(W,H));sd=ImageDraw.Draw(shadow)
    sd.text((x+131,ty+3),text,font=f,fill=(255,255,255,94) if motif=="ice" else (0,0,0,100))
    im=Image.alpha_composite(im,shadow.filter(ImageFilter.GaussianBlur(3)))
    pen=ImageDraw.Draw(im)
    draw_mark(pen,x,47,ink)
    pen.text((x+131,ty),text,font=f,fill=ink)
    mask=Image.new("L",(W,H));ImageDraw.Draw(mask).rounded_rectangle((0,0,W-1,H-1),radius=100,fill=255)
    im.putalpha(mask)
    directory=ASSETS/f"badge-{ident}.imageset"
    directory.mkdir(parents=True,exist_ok=True)
    im.save(directory/"badge.png",optimize=True)
    (directory/"Contents.json").write_text(json.dumps({"images":[{"filename":"badge.png","idiom":"universal"}],"info":{"author":"xcode","version":1}},indent=2)+"\n")
    return im

if __name__=="__main__":
    badges=[make_badge(s) for s in specs]
    preview=Image.new("RGB",(1200,1190),"#101215")
    draw=ImageDraw.Draw(preview)
    draw.text((52,42),"OPENED CHAT",font=font(FONT,48),fill="#F5F7FA")
    draw.text((54,109),"КОЛЛЕКЦИЯ БЕЙДЖЕЙ   /   10 ВАРИАНТОВ",font=font(REGULAR,25),fill="#9BA4AD")
    for i,(spec,badge) in enumerate(zip(specs,badges)):
        col,row=i%2,i//2
        left=48+col*565
        top=172+row*193
        selected=i==3
        draw.rounded_rectangle((left,top,left+540,top+172),radius=30,
                               fill="#191C20",outline="#6AEBB9" if selected else "#31363C",width=2)
        draw.text((left+19,top+21),f"{i+1:02d}   {spec[1]}",font=font(FONT,26),fill="#E7EAEE")
        if i>=5:
            draw.rounded_rectangle((left+440,top+19,left+519,top+53),radius=13,fill="#263D35")
            draw.text((left+479,top+36),"NEW",font=font(FONT,17),anchor="mm",fill="#B2F3D2")
        elif selected:
            draw.ellipse((left+486,top+22,left+515,top+51),fill="#6AEBB9")
            draw.line([(left+494,top+37),(left+500,top+42),(left+509,top+30)],fill="#10241B",width=4,joint="curve")
        resized=badge.resize((498,100),Image.Resampling.LANCZOS)
        preview.paste(resized,(left+21,top+60),resized)
    draw.text((52,1154),"Две колонки   •   исходные 5 + новые 5   •   один и тот же дизайн в приложении",font=font(REGULAR,21),fill="#8D97A0")
    output=Path(os.environ.get("BADGE_PREVIEW","/tmp/OpenedChat-Badges.png"))
    preview.save(output,optimize=True)
