"""CPU reference model of arccc expression parsing (docs/DESIGN.md, section 7.2).

Checks that nearest-smaller-key parents give the same trees as precedence climbing.
"""
import random
B={o:p for p,os in enumerate(["|| ","&&","|","^","&","== !=","< > <= >=","<< >>","+ -","* / %"],4) for o in os.split()}
B.update({"=":2,"+=":2,",":1})
R=lambda o,k:k=="pre" or o in("=","+=","?:")
def gen(d):
    t=[]
    for _ in range(random.randint(0,3)): t.append(("pre",random.choice("-!~*&"),14))
    t.append(("atom","x%d"%random.randint(0,99),0))
    for _ in range(random.randint(0,2)): t.append(("post",random.choice(["++","--",".f","()"]),15))
    if d and random.random()<.93:
        if random.random()<.15: t.append(("bin","?:",3))
        else: o=random.choice(list(B)); t.append(("bin",o,B[o]))
        t+=gen(d-1)
    return t
def climb(t):
    i=0
    def un():
        nonlocal i
        k,o,p=t[i]
        if k=="pre": i+=1; return (o,un())
        i+=1; e=o
        while i<len(t) and t[i][0]=="post": e=("post"+t[i][1],e); i+=1
        return e
    def ex(m):
        nonlocal i
        l=un()
        while i<len(t) and t[i][2]>=m:
            k,o,p=t[i]; i+=1; l=(o,l,ex(p if R(o,k) else p+1))
        return l
    return ex(1)
def cart(t):
    ops=[i for i,x in enumerate(t) if x[0]!="atom"]; n=len(t)
    key={i:(t[i][2],i if R(t[i][1],t[i][0]) else -i) for i in ops}
    ch={i:[None,None] for i in ops}; root=None
    for i in range(n):
        me=key.get(i,(99,0))
        L=next((j for j in range(i-1,-1,-1) if j in key and key[j]<me),None); Q=next((j for j in range(i+1,n) if j in key and key[j]<me),None)
        if L is None and Q is None: root=i;continue
        if Q is None or(L is not None and key[L]>key[Q]): ch[L][1]=i
        else: ch[Q][0]=i
    def b(i):
        k,o,p=t[i]
        if k=="atom":return o
        l,r=ch[i]
        if k=="pre": assert l is None,(t,i); return (o,b(r))
        if k=="post": assert r is None; return ("post"+o,b(l))
        return (o,b(l),b(r))
    return b(root)
random.seed(1); n=50000
for _ in range(n):
    t=gen(random.randint(0,14)); assert climb(t)==cart(t),t
print("expression trees equal to precedence climbing:",n)
