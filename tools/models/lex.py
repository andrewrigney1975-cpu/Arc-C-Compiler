"""CPU reference model of the arccc lexer (docs/DESIGN.md, section 5).

Usage: python lex.py [--gpu path/to/arccc.exe] [C files...]
Compares token starts and kinds with Clang's raw tokens for a built-in file of
awkward cases plus any files given. Set ARCCC_CLANG if Clang is elsewhere.
With --gpu, also compares the GPU lexer with this model. Line splices are removed
first, because the GPU lexer does not handle them until milestone 2.
C++'s `::` is reported as a difference, because C99 lexes it as two tokens.
"""
import os,sys,re,subprocess,tempfile
N,SL,LC,BC,BS,ST,SE,CH,CE,ID,NU,NE,D1,D2=range(14)
OPS=sorted("[ ] ( ) { } . -> ++ -- & * + - ~ ! / % << >> < > <= >= == != ^ | && || ? : ; ... = *= /= %= += -= <<= >>= &= ^= |= , # ## <: :> <% %> %: %:%:".split(),key=lambda x:-len(x))
P=set("".join(OPS))
al=lambda c:c.isalnum() or c in "_$" or ord(c)>127
def step(s,c):
    if s==LC: return N if c=="\n" else LC
    if s==BC: return BS if c=="*" else BC
    if s==BS: return N if c=="/" else BS if c=="*" else BC
    if s==ST: return SE if c=="\\" else N if c in '"\n' else ST
    if s==SE: return ST
    if s==CH: return CE if c=="\\" else N if c in "'\n" else CH
    if s==CE: return CH
    if s==SL and c=="/": return LC
    if s==SL and c=="*": return BC
    if s==ID and al(c): return ID
    if s in(NU,NE):
        if c in "eEpP": return NE
        if al(c) or c==".": return NU
        if s==NE and c in "+-": return NU
    if s in(D1,D2) and c in "0123456789": return NU
    if s==D1 and c==".": return D2
    if s==D2 and c==".": return N
    if c=="/": return SL
    if c=='"': return ST
    if c=="'": return CH
    if c==".": return D1
    if c in "0123456789": return NU
    if al(c): return ID
    return N
def vec(c): return sum(step(s,c)<<(4*s) for s in range(14))
def comp(f,g): return sum(((g>>(4*((f>>(4*s))&15)))&15)<<(4*s) for s in range(14))
def lex(src):
    t=[];m=[];i=0
    while i<len(src):
        if src[i]=="\\" and src[i+1:i+2]=="\n": i+=2; continue
        t.append(src[i]);m.append(i);i+=1
    t.append("\n");m.append(i); n=len(t)
    cache={c:vec(c) for c in set(t)}; vs=[cache[c] for c in t]
    # chunked composition, as the GPU would do it
    ent=[N]; 
    for k in range(0,n,256):
        f=vs[k]
        for v in vs[k+1:k+256]: f=comp(f,v)
        ent.append((f>>(4*ent[-1]))&15)
    b=[];a=[]
    for k in range(0,n,256):
        s=ent[k//256]
        for v in vs[k:k+256]: b.append(s); s=(v>>(4*s))&15; a.append(s)
    lit={ST,SE,CH,CE,LC,BC,BS}
    kind=[None]*n
    for i,c in enumerate(t):
        if a[i]==ID and b[i]!=ID: kind[i]="id"
        elif a[i] in(NU,NE) and b[i] not in(NU,NE): kind[i-1 if b[i] in(D1,D2) else i]="num"
        elif a[i]==ST and b[i] not in lit: kind[i]="str"
        elif a[i]==CH and b[i] not in lit: kind[i]="chr"
    skip=0
    for i,c in enumerate(t):
        if skip: skip-=1; continue
        if c in P and b[i] not in lit and a[i] in(N,SL,D1,D2) and kind[i] is None and not(b[i]==NE and c in "+-" and a[i]==NU):
            if c=="/" and i+1<n and a[i+1] in(LC,BC) and b[i+1]==SL: continue
            if c=="/" and b[i]==BS: continue
            s="".join(t[i:i+4]); o=next(o for o in OPS if s.startswith(o)); kind[i]="p"; skip=len(o)-1
    for i in range(n-1):
        if kind[i]=="id" and t[i]=="L" and kind[i+1] in("str","chr"): kind[i]=kind[i+1]; kind[i+1]=None
    return [(m[i],kind[i]) for i in range(n) if kind[i]]
CL=os.environ.get("ARCCC_CLANG",r"C:\Program Files (x86)\Intel\oneAPI\compiler\latest\bin\compiler\clang.exe")
def ref(path,src):
    r=subprocess.run([CL,"-cc1","-std=c99","-dump-raw-tokens",path],capture_output=True).stderr.decode("latin1").replace("\r\n","\n")
    ls=[0]+[i+1 for i,c in enumerate(src) if c=="\n"]; out=[]
    for x in re.finditer(r"^(\w+) '(?:(?!\n\w+ ').)*?Loc=<[^\n]*?:(\d+):(\d+)>$",r,re.M|re.S):
        k=x[1]
        if k in("unknown","comment","eof"): continue
        k={"raw_identifier":"id","numeric_constant":"num","string_literal":"str","wide_string_literal":"str","char_constant":"chr","wide_char_constant":"chr"}.get(k,"p")
        o=ls[int(x[2])-1]+int(x[3])-1
        while src[o:o+2]=='\\\n': o+=2
        out.append((o,k))
    return out
def gpu(exe,path):
    kinds={1:"id",2:"num",3:"str",4:"chr"}
    r=subprocess.run([exe,"--tokens",path],capture_output=True,text=True,check=True)
    rows=[tuple(map(int,l.split())) for l in r.stdout.splitlines()]
    return [(p,kinds.get(k,"p")) for k,p,_ in rows if k!=5]  # 5 is a stray character
if __name__=="__main__":
    args=sys.argv[1:]; exe=None
    if args[:1]==["--gpu"]: exe=os.path.abspath(args[1]); args=args[2:]
    nasty='a+++++b; x/**/y//z\\\nstill\n"a\\"/*"\'"\' 1.5e+3+.5 a.b1.2 ..5 ...5 1...5 0x1p-3-1 e+1 L"w" L\'c\' x->y>>=2<<=3 %:%: <:a:> a/ *p /=/ //\n/***/ q /* * / **/ r "s//" i\\\nd\n'
    tot=bad=0
    with tempfile.TemporaryDirectory() as d:
        cur=os.path.join(d,"cur.c")
        for p in [None]+args:
            s=nasty if p is None else open(p,"rb").read().decode("latin1").replace("\r\n","\n")
            open(cur,"wb").write(s.encode("latin1"))
            g,r=lex(s),ref(cur,s); tot+=len(r)
            if not r: sys.exit("Clang produced no tokens")
            diff=sorted(set(g)^set(r)); bad+=bool(diff)
            print(os.path.basename(p or "(built-in)"),"tokens",len(r),"MATCH" if g==r else f"DIFF {len(diff)} e.g. {[(o,k,s[max(0,o-15):o+15]) for o,k in diff[:4]]}")
            if exe:
                u=s.replace("\\\n",""); open(cur,"wb").write(u.encode("latin1"))
                m,g=lex(u),gpu(exe,cur); diff=sorted(set(g)^set(m)); bad+=g!=m
                print("    GPU against model:",len(m),"MATCH" if g==m else f"DIFF {len(diff)} e.g. {[(o,k,u[max(0,o-15):o+15]) for o,k in diff[:4]]}")
    print("total tokens",tot,"files differing",bad)
    sys.exit(bad>0)
