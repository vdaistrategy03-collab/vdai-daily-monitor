"""Complete outstanding official texts from a measured run. Isolated, no publication or search."""
from concurrent.futures import ThreadPoolExecutor,wait,FIRST_COMPLETED
from pathlib import Path
import argparse,sqlite3,time,sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
import monitor_day as md
from monitor_store import ROOT,read,write,digest,now,task_key
from monitor_originals import OriginalQueue

def main():
    cli=argparse.ArgumentParser()
    cli.add_argument("--source",type=Path,required=True)
    cli.add_argument("--output",type=Path,required=True)
    cli.add_argument("--seconds",type=int,default=1150)
    args=cli.parse_args()
    started=time.monotonic()
    start=now()
    src=args.source.resolve()
    out=args.output.resolve()
    if src==out or not all(p.is_relative_to(ROOT/"logs/qa") for p in (src,out)):
        raise ValueError("Supply separate QA folders")
    f=src/"days"/start.date().isoformat()
    report=read(next(f.glob("measurement_*.json")))
    data=report["lanes"]["regulation"]
    old=f/"regulation"
    audit=old/"research_audit"
    if digest(audit/"input.json")!=data["plan"] or digest(audit/"evidence.json")!=data["hash"]:
        raise ValueError("Changed audited input")
    d=md.Day(out,start,"dry")
    if not d.database.exists():
        a=sqlite3.connect((src/"monitor.sqlite3").as_uri()+"?mode=ro",uri=True)
        b=sqlite3.connect(d.database)
        try:
            a.backup(b)
        finally:
            b.close()
            a.close()
    d.job=read(f/"day.json")
    d.model=read(f/"model.json")["model"]
    lane=md.Lane(d,"regulation")
    lane.plan=read(audit/"input.json")
    pending=[dict(mode="source",bucket=g["bucket"],id=g["id"],source_urls=[p["url"] for p in g["proof"]])
        for g in lane.plan["terminal_gaps"] if g["kind"]=="source" and "_full_" in g["bucket"]]
    q=OriginalQueue(lane,pending)
    work=lane.folder/"reading"
    work.mkdir(exist_ok=True)
    number=max((int(p.name) for p in work.iterdir() if p.name.isdigit()),default=0)
    active={}
    result=lane.folder/("supplement_"+start.strftime("%H%M%S")+".json")
    write(result,dict(start=start.isoformat(),source=str(src),pages=len(q.chunks),previous=q.reused))
    failures=0
    with ThreadPoolExecutor(max_workers=4) as pool:
        while True:
            left=int(args.seconds-(time.monotonic()-started))
            busy={task_key(t) for _,tasks in active.values() for t in tasks}
            while len(active)<4 and left>55 and failures<3 and not d.quota.is_set():
                tasks=q.next_batch(busy)
                if not tasks:
                    break
                number+=1
                folder=work/f"{number:04d}"
                with lane.db:
                    for t in tasks:
                        lane.db.execute("""INSERT INTO attempts VALUES(?,?,?,1,'reading',?)
                        ON CONFLICT(stamp,lane,key) DO UPDATE SET n=n+1,last_pass=excluded.last_pass""",
                        (lane.stamp,lane.name,task_key(t),number))
                busy.update(task_key(t) for t in tasks)
                active[pool.submit(q.run,folder,tasks,number,min(left,480))]=(folder,tasks)
            if not active:
                break
            done,_=wait(active,return_when=FIRST_COMPLETED)
            for future in done:
                folder,tasks=active.pop(future)
                try:
                    if future.result()==75:
                        d.block_quota()
                except Exception as e:
                    write(folder/"failure.txt",str(e)[:200])
                before=len(q.reviews)
                q.import_pages(folder,tasks)
                failures=failures+1 if len(q.reviews)==before else 0
    lane.db.close()
    rec=read(result)
    rec.update(end=now().isoformat(),elapsed=round(time.monotonic()-started,2),reviewed=len(q.reviews),
        remaining=len(q.chunks)-len(q.reviews),quota=d.quota.is_set())
    write(result,rec)
    print(rec)
    return 0 if rec['remaining']==0 else 2

if __name__=="__main__":
    raise SystemExit(main())
