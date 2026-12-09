"""Generate the original PocketMouse iOS icon. Uses only Python stdlib."""
from pathlib import Path
import math
import struct
import zlib

SIZE = 1024
def mix(a, b, t):
    return tuple(int(x + (y-x)*t) for x,y in zip(a,b))
def smooth(d):
    return max(0.0, min(1.0, 0.5-d))
def rounded(x,y,cx,cy,hx,hy,r):
    qx,qy=abs(x-cx)-hx+r,abs(y-cy)-hy+r
    return math.hypot(max(qx,0),max(qy,0))+min(max(qx,qy),0)-r
def line_distance(x,y,a,b):
    dx,dy=b[0]-a[0],b[1]-a[1]
    t=max(0,min(1,((x-a[0])*dx+(y-a[1])*dy)/(dx*dx+dy*dy)))
    return math.hypot(x-a[0]-t*dx,y-a[1]-t*dy)
def polygon(x,y,vertices):
    inside=False
    for a,b in zip(vertices,vertices[1:]+vertices[:1]):
        if (a[1]>y)!=(b[1]>y) and x<(b[0]-a[0])*(y-a[1])/(b[1]-a[1])+a[0]:
            inside=not inside
    return inside
pointer=[(495,409),(495,695),(566,627),(621,737),(674,709),(617,605),(716,605)]
rows=bytearray()
for y in range(SIZE):
    rows.append(0)
    for x in range(SIZE):
        glow=max(0,1-math.hypot(x-740,y-240)/850)
        col=mix((8,15,31),(22,76,143),glow*0.82)
        d=rounded(x,y,512,510,260,326,108)
        if d<18:
            col=mix(col,(16,36,65),smooth(d))
            col=mix(col,(100,205,255),smooth(abs(d+5)-4))
        if 260<x<764 and 188<y<382:
            divider=line_distance(x,y,(258,382),(766,382))
            col=mix(col,(104,191,245),smooth(divider-3))
        wheel=rounded(x,y,512,288,20,49,20)
        col=mix(col,(117,225,255),smooth(wheel))
        if 490<x<720 and 405<y<742 and polygon(x,y,pointer):
            col=mix((115,219,255),(238,250,255),max(0,1-(y-409)/340))
        rows.extend(col)
def chunk(tag,data):
    return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data)&0xffffffff)
png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",SIZE,SIZE,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(rows,9))+chunk(b"IEND",b"")
path=Path(__file__).resolve().parents[1]/"BTRemote/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
path.write_bytes(png)
print("Generated",path)
