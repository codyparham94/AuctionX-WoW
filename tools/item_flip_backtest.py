"""Backtest for buying cheap stackable items and relisting them, on the price database (read-only).
usage: python item_flip_backtest.py <checkout with data/auctionx.db> <output folder> [24 h deposit share]"""
import sys,os,sqlite3,csv,time,bisect,statistics as st
from collections import defaultdict
SRC,OUT=sys.argv[1],sys.argv[2]
sys.path.insert(0,SRC)
import axparse as A
H="Alliance-18"; DAY=86400; CUT=.05; DEP=float(sys.argv[3]) if len(sys.argv)>3 else .6
db=sqlite3.connect("file:%s?mode=ro"%os.path.join(SRC,"data","auctionx.db").replace("\\","/"),uri=True)
scans=db.execute("SELECT id,t FROM scans WHERE house=? AND kind='api' AND summary=0 ORDER BY t",(H,)).fetchall()
last=db.execute("SELECT data FROM api_last WHERE house=?",(H,)).fetchone()
com=set()
for v in A.unpack(last[0]).values():
    p=v.split(",")
    if len(p)>4 and p[4]=="1": com.add(int(p[0]))
info={i:(n,s or 0) for i,n,s in db.execute("SELECT id,name,sell FROM items")}
f=lambda t:time.strftime("%m-%d %H:%M",time.gmtime(t))
print("scans",len(scans),f(scans[0][1]),f(scans[-1][1]),"commodities",len(com))
gaps=[b[1]-a[1] for a,b in zip(scans,scans[1:])]; print("gap median min",st.median(gaps)/60,"gaps>6h",sum(g>21600 for g in gaps))
# keep one snapshot per ~hour
keep=[];
for s in scans:
    if not keep or s[1]-keep[-1][1]>=3000: keep.append(s)
T=[t for _,t in keep]; N=len(T)
L=defaultdict(dict)
for k,(sid,t) in enumerate(keep):
    for i,s in A.scan_ladders(db,sid).items():
        if i in com and s and s[0]!="S": L[i][k]=[(p,q) for p,q,_ in A.ladder(s)]
print("hourly snapshots",N,"items",len(L))
exact=defaultdict(int); est=defaultdict(int); ex=[]
for t,dt,data in db.execute("SELECT t,dt,data FROM sales WHERE house=? AND exact=1",(H,)):
    ex.append((t-dt,t))
    for i,n in A.unpack(data).items(): exact[i]+=int(n)
ex.sort(); exs=[a for a,_ in ex]
def covered(t):
    j=bisect.bisect_right(exs,t)-1
    return j>=0 and ex[j][1]>=t
cov=[k>0 and covered(T[k]-60) for k in range(N)]
class I: pass
items={}
for i,ld in L.items():
    if len(ld)<N*.5: continue
    x=I(); x.ld=ld; x.m=[None]*N; x.q=[0]*N; x.tr=[()]*N
    for k,l in ld.items(): x.m[k]=A.market_price(l); x.q[k]=sum(q for _,q in l)
    for k in range(1,N):
        b=ld.get(k-1)
        if not b or T[k]-T[k-1]>21600: continue
        a=dict(ld.get(k,()))
        kept=[p for p,_ in b if a.get(p,0)>0]; fl=min(kept) if kept else b[0][0]
        x.tr[k]=[(p,q-a.get(p,0)) for p,q in b if p<=fl and q>a.get(p,0)]
        if cov[k]: est[i]+=sum(q for _,q in x.tr[k])
    items[i]=x
tot=sum(exact[i] for i in items)/max(1,sum(est[i] for i in items)) or .6
print("exact/estimated units sold overall %.2f"%tot)
for i,x in items.items():
    s=min(1,exact[i]/est[i]) if est[i]>=20 else min(1,tot)
    x.v=[s*sum(q for _,q in t) for t in x.tr]; x.s=s; x.c=[0]
    for v in x.v: x.c.append(x.c[-1]+v)
def feat(x,k):
    a=bisect.bisect_left(T,T[k]-7*DAY); mid=bisect.bisect_left(T,T[k]-3*DAY)
    w=[m for m in x.m[a:k] if m]
    if T[k]-T[0]<6*DAY or len(w)<.6*(k-a) or len(w)<60: return None
    U=min(st.median(w),sum(w)/len(w)); old=[m for m in x.m[a:mid] if m]; new=[m for m in x.m[mid:k] if m]
    if not old or not new: return None
    b=0;low=False
    for m in w:
        if m<.8*U: low=True
        elif low and m>=.95*U: b+=1; low=False
    age=0;j=k
    while j>a and (x.m[j] or U)<.85*U: j-=1
    age=(T[k]-T[j])/3600
    qs=[q for q in x.q[a:k] if q]
    return U,st.median(new)/st.median(old),b,(x.c[k+1]-x.c[a])/((T[k]-T[a])/DAY),x.q[k]/(sum(qs)/len(qs)),age
def take(l,lim,maxu,maxc):
    n=c=0
    for p,q in l:
        if p>lim: break
        g=int(min(q,maxu-n,(maxc-c)//p))
        if g<=0: break
        n+=g;c+=g*p
        if g<q: break
    return n,c
F={}
def F_(i,k):
    if (i,k) not in F: F[i,k]=feat(items[i],k)
    return F[i,k]
def sell(x,k0,n,P,end,dep):
    """units at P from snapshot k0; -> revenue net, unsold, deposits lost, hours to last sale"""
    rev=lost=0;hrs=0
    for k in range(k0+1,N):
        if T[k]>end or n<=0: break
        g=min(n,x.s*sum(q for p,q in x.tr[k] if p>=P))
        if g>0: n-=g;rev+=g*P*(1-CUT);hrs=(T[k]-T[k0])/3600
        lost+=n*dep*(T[k]-T[k-1])/DAY
    return rev,n,lost,hrs
def at(x,t):
    j=bisect.bisect_right(T,t)-1
    while j>0 and not x.m[j]: j-=1
    return x.m[j]
def run(thr,capd,H_,rel=1.0,step=6,maxc=200000,lag=0,exit_mult=None):
    ev=[]
    for i,x in items.items():
        busy=0;dep=info.get(i,("",0))[1]*DEP
        for k in range(0,N-1,step):
            if T[k]<busy or not x.m[k] or T[k]+H_*DAY>T[-1]: continue
            if x.ld[k][0][0]>1.0*(x.m[k]*2): continue
            ft=F_(i,k)
            if not ft: continue
            U,tr,b,vol,gl,age=ft
            if vol<5: continue
            kb=k+lag
            if kb not in x.ld: continue
            n,c=take(x.ld[kb],thr*U,max(1,capd*vol) if capd else 1e12,maxc if capd else 1e12)
            if n<1: continue
            P=int(U*rel)
            if n*P*(1-CUT)-c<1000: continue
            rev,left,lost,hrs=sell(x,kb,n,P,T[k]+H_*DAY,dep)
            mk=at(x,T[k]+H_*DAY)
            val=left*min(mk,U)*.95*(1-CUT)
            busy=T[k]+(max(6*3600,hrs*3600) if left<1 else H_*DAY)
            ev.append(dict(i=i,t=T[k],n=n,c=c,r=c/n/U,U=U,tr=tr,b=b,vol=vol,gl=gl,age=age,sold=1-left/n,hrs=hrs,cash=rev-lost-c,pnl=rev+val-lost-c,lost=lost,mk=mk/U))
    return ev
SPLIT=(T[0]+7*DAY+T[-1]-3*DAY)/2
print("first half entries before",f(SPLIT))
def line(tag,ev):
    o=[]
    for part in (0,1):
        e=[z for z in ev if (z["t"]>=SPLIT)==bool(part)]
        c=sum(z["c"] for z in e)
        if not e: o.append("none"); continue
        top=sorted((z["pnl"] for z in e),reverse=True)[:3]
        o.append("n%d items%d cost%.0fg pnl%+.1fg(cash%+.1f) roi%+.0f%% win%.0f%% sold%.0f%% med_roi%+.0f%% ex-top3%+.1fg"%(len(e),len({z["i"] for z in e}),c/1e4,sum(z["pnl"] for z in e)/1e4,sum(z["cash"] for z in e)/1e4,100*sum(z["pnl"] for z in e)/c,100*sum(z["pnl"]>0 for z in e)/len(e),100*sum(z["sold"] for z in e)/len(e),100*st.median(z["pnl"]/z["c"] for z in e),(sum(z["pnl"] for z in e)-sum(top))/1e4))
    print("%-34s A: %s\n%34s B: %s"%(tag,o[0],"",o[1]))
print("\n== threshold (cap 1 day of sales, 20g/item, hold 3d, relist at usual)")
E={}
for th in (.9,.8,.7,.6,.5): E[th]=run(th,1,3); line("buy<=%.0f%%"%(th*100),E[th])
print("\n== quantity (buy<=80%, 3d)")
for cd in (.25,.5,1,2,0): line("cap %s days sales"%(cd or "none: ALL under target, x"),run(.8,cd,3))
print("\n== hold time / relist price (buy<=80%, cap1)")
for h in (1,3,5): line("hold %dd"%h,run(.8,1,h))
for r in (.9,.95,1.05): line("relist %.2f"%r,run(.8,1,3,rel=r))
line("bought 1 snapshot later",run(.8,1,3,lag=1)); line("look every hour",run(.8,1,3,step=1))
print("\n== filters")
FL={"all":lambda z:1,"falling(<.9)":lambda z:z["tr"]<.9,"not falling":lambda z:z["tr"]>=.9,"rising(>1.05)":lambda z:z["tr"]>1.05,"bounced before":lambda z:z["b"]>0,"never bounced":lambda z:z["b"]==0,"fresh dip<=12h":lambda z:z["age"]<=12,"old dip>24h":lambda z:z["age"]>24,"glut>1.5x":lambda z:z["gl"]>1.5,"stock normal":lambda z:z["gl"]<=1.2,"vol5-20":lambda z:z["vol"]<20,"vol20-100":lambda z:20<=z["vol"]<100,"vol100+":lambda z:z["vol"]>=100,"nf+vol20":lambda z:z["tr"]>=.9 and z["vol"]>=20,"nf+vol20+bounced":lambda z:z["tr"]>=.9 and z["vol"]>=20 and z["b"]>0,"nf+vol20+stock ok":lambda z:z["tr"]>=.9 and z["vol"]>=20 and z["gl"]<=1.2,"nf+vol20+fresh":lambda z:z["tr"]>=.9 and z["vol"]>=20 and z["age"]<=12}
for th in (.8,.7):
    for n,g in FL.items(): line("<=%.0f%% %s"%(th*100,n),[z for z in E[th] if g(z)])
print("\n== recovery: market avg <= x of usual -> back to >=95% within 1/3/5 days")
for lo,hi in ((.85,.95),(.75,.85),(.6,.75),(0,.6)):
    for nm,g in (("falling",lambda t:t<.9),("steady",lambda t:t>=.9)):
        n=0;c=[0,0,0]
        for i,x in items.items():
            busy=0
            for k in range(0,N,6):
                if T[k]<busy or not x.m[k] or T[k]+5*DAY>T[-1]: continue
                ft=F_(i,k)
                if not ft or ft[3]<20 or not lo<x.m[k]/ft[0]<=hi or not g(ft[1]): continue
                n+=1;busy=T[k]+3*DAY
                for j,d in enumerate((1,3,5)):
                    e=bisect.bisect_right(T,T[k]+d*DAY)
                    c[j]+=any(m and m>=.95*ft[0] for m in x.m[k+1:e])
        if n: print("%.2f-%.2f %-8s n%d  %s"%(lo,hi,nm,n," ".join("%.0f%%"%(100*v/n) for v in c)))
print("\n== averaging down (5d hold, same max gold): lump vs 3 parts (next part 10%+ under last buy, 12h+ later)")
def dca(z,parts):
    i=z["i"];x=items[i];k0=T.index(z["t"]);U=z["U"];dep=info.get(i,("",0))[1]*DEP;end=z["t"]+5*DAY
    C=z["c"]/parts;inv=0;cost=rev=lost=0;lp=None;lt=0;nb=0
    for k in range(k0,N):
        if T[k]>end: break
        if k>k0 and inv>0:
            g=min(inv,x.s*sum(q for p,q in x.tr[k] if p>=int(U)));inv-=g;rev+=g*int(U)*(1-CUT);lost+=inv*dep*(T[k]-T[k-1])/DAY
        if nb<parts and k in x.ld and (nb==0 or (inv>0 and T[k]-lt>=12*3600)):
            n,c=take(x.ld[k],.8*U if nb==0 else .9*lp,1e12 if parts==1 else max(1,z["n"]),C+ (0 if parts==1 else 0))
            if n: inv+=n;cost+=c;lp=c/n;lt=T[k];nb+=1
    val=inv*min(at(x,end),U)*.95*(1-CUT)
    return cost,rev+val-lost-cost,nb
E5=run(.8,1,5)
for nm,g in (("all",lambda z:1),("not falling",lambda z:z["tr"]>=.9),("falling",lambda z:z["tr"]<.9)):
    e=[z for z in E5 if g(z)]
    for parts in (1,3):
        r=[dca(z,parts) for z in e]; c=sum(a for a,_,_ in r)
        if c: print("%-12s parts%d n%d cost%.0fg pnl%+.1fg roi%+.1f%% win%.0f%% worst%+.1fg used2+%d; events where a 2nd part was bought: "%(nm,parts,len(r),c/1e4,sum(b for _,b,_ in r)/1e4,100*sum(b for _,b,_ in r)/c,100*sum(b>0 for _,b,_ in r)/len(r),min(b for _,b,_ in r)/1e4,sum(n>1 for _,_,n in r)),end="")
        if c:
            two=[z for z in e if dca(z,3)[2]>1]; r2=[dca(z,parts) for z in two]; c2=sum(a for a,_,_ in r2)
            print("n%d pnl%+.1fg roi%+.1f%%"%(len(two),sum(b for _,b,_ in r2)/1e4,100*sum(b for _,b,_ in r2)/max(1,c2)))
ev=E[.8]; print("\n== pnl by entry day (<=80%)")
d=defaultdict(float)
for z in ev: d[f(z["t"])[:5]]+=z["pnl"]/1e4
print(" ".join("%s:%+.1f"%kv for kv in sorted(d.items())))
by=defaultdict(float)
for z in ev: by[z["i"]]+=z["pnl"]/1e4
s=sorted(by.items(),key=lambda kv:-kv[1])
print("best",[(info.get(i,("?",))[0],round(v,1)) for i,v in s[:15]]); print("worst",[(info.get(i,("?",))[0],round(v,1)) for i,v in s[-15:]])
print("\n== now: under 85% of usual, vol>=20 (name|usual|floor|units<=80%|cost|next price|sold/day|trend|bounces|stock x|dip h)")
k=N-1; rows=[]
for i,x in items.items():
    if not x.m[k]: continue
    ft=feat(x,k)
    if not ft or ft[3]<20: continue
    U,tr,b,vol,gl,age=ft; l=x.ld[k]; n,c=take(l,.8*U,1e12,1e12)
    if n and n*U*.95-c>=1000:
        nx=next((p for p,_ in l if p>.8*U),0); m=min(n,vol)
        rows.append((m*U*.95-c/n*m,"%d %s|%d|%d|%d|%d|%d|%.0f|%.2f|%d|%.2f|%.0f"%(i,info.get(i,("?",))[0],U,l[0][0],n,c,nx,vol,tr,b,gl,age)))
print(len(rows)); print("\n".join(r for _,r in sorted(rows,reverse=True)[:25]))
os.makedirs(OUT,exist_ok=True)
with open(os.path.join(OUT,"events80.csv"),"w",newline="",encoding="utf-8") as fh:
    w=csv.DictWriter(fh,list(ev[0])+["name"] if ev else ["i"]); w.writeheader()
    for z in ev: w.writerow(dict(z,name=info.get(z["i"],("?",))[0]))
