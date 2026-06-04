#!/usr/bin/env python3
"""读回 Figma 导出的 SVG，解析每个命名图层的精确坐标。
兼容三种写法：
  1) <g id="name"><rect x y width height .../></g>      (本工具初始格式)
  2) <g id="name" transform="translate(tx,ty)"><rect .../></g>  (Figma 常见)
  3) <rect id="name" x y width height .../>             (扁平)
matrix(a,b,c,d,e,f) 取 e,f 作平移，a,d 作缩放。
用法: python3 read_layout.py <svg文件>
输出: 每个 id 的 x,y,w,h (四舍五入整数，左上角原点，与 Swift 逻辑坐标 1:1)
"""
import sys, re, xml.etree.ElementTree as ET

WANTED = ["board","next","stats","title","ctrlPanel",
          "btn_set","btn_start","btn_pause","btn_quit"]

def parse_transform(t):
    """返回 (tx, ty, sx, sy)。只处理 translate 和 matrix。"""
    tx=ty=0.0; sx=sy=1.0
    if not t: return tx,ty,sx,sy
    m = re.search(r'translate\(\s*([-\d.eE]+)[ ,]+([-\d.eE]+)', t)
    if m: tx,ty = float(m.group(1)), float(m.group(2))
    m2 = re.search(r'matrix\(\s*([-\d.eE]+)[ ,]+([-\d.eE]+)[ ,]+([-\d.eE]+)[ ,]+([-\d.eE]+)[ ,]+([-\d.eE]+)[ ,]+([-\d.eE]+)', t)
    if m2:
        a,b,c,d,e,f = [float(x) for x in m2.groups()]
        sx,sy,tx,ty = a,d,e,f
    m3 = re.search(r'scale\(\s*([-\d.eE]+)(?:[ ,]+([-\d.eE]+))?', t)
    if m3:
        sx = float(m3.group(1)); sy = float(m3.group(2)) if m3.group(2) else sx
    return tx,ty,sx,sy

def localname(tag): return tag.split('}')[-1]

def main(path):
    tree = ET.parse(path); root = tree.getroot()
    found = {}
    # 遍历所有元素，带父链 transform 累计
    def walk(el, acc_tx, acc_ty, acc_sx, acc_sy):
        tx,ty,sx,sy = parse_transform(el.get('transform'))
        ctx = acc_tx + acc_sx*tx
        cty = acc_ty + acc_sy*ty
        csx = acc_sx*sx; csy = acc_sy*sy
        elid = el.get('id')
        # 如果是 rect/path/g 且 id 在目标里，且本身或子里有 rect 几何
        if localname(el.tag) == 'rect':
            x = float(el.get('x',0)); y=float(el.get('y',0))
            w = float(el.get('width',0)); h=float(el.get('height',0))
            gx = ctx + csx*x; gy = cty + csy*y
            gw = csx*w; gh = csy*h
            # 归属：rect 自身 id，否则父 g 的 id（用 el 上挂的 _gid）
            rid = elid or getattr(el,'_gid',None)
            if rid in WANTED and rid not in found:
                found[rid] = (gx,gy,gw,gh)
        for ch in el:
            # 把当前 g 的 id 下传给子 rect 作归属候选
            if localname(el.tag)=='g' and elid:
                ch._gid = elid
            walk(ch, ctx, cty, csx, csy)
    walk(root, 0,0,1,1)
    # 输出
    print("# id        x     y     w     h")
    swift = {}
    for k in WANTED:
        if k in found:
            x,y,w,h = found[k]
            print(f"{k:11s} {round(x):5d} {round(y):5d} {round(w):5d} {round(h):5d}")
            swift[k] = (round(x),round(y),round(w),round(h))
        else:
            print(f"{k:11s} <未找到>")
    print("\n# --- 可直接填进 Swift ---")
    if all(k in swift for k in ["board","next","stats","title","ctrlPanel"]):
        b=swift["board"]; n=swift["next"]; s=swift["stats"]; t=swift["title"]; c=swift["ctrlPanel"]
        print(f"private let boardRect = CGRect(x: {b[0]}, y: {b[1]}, width: {b[2]}, height: {b[3]})")
        print(f"private let nextRect  = CGRect(x: {n[0]}, y: {n[1]}, width: {n[2]}, height: {n[3]})")
        print(f"private let statRect  = CGRect(x: {s[0]}, y: {s[1]}, width: {s[2]}, height: {s[3]})")
        print(f"private let titleRect = CGRect(x: {t[0]}, y: {t[1]}, width: {t[2]}, height: {t[3]})")
        print(f"private let ctrlPanelRect = CGRect(x: {c[0]}, y: {c[1]}, width: {c[2]}, height: {c[3]})")

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv)>1 else "qtetris_layout.svg")
