"""Time the same discovery and research validator used by the daily coordinator. No publish."""
import argparse
from concurrent.futures import ThreadPoolExecutor,as_completed
from datetime import timedelta
from pathlib import Path
import sys
import time
import sqlite3
sys.path.insert(0,str(Path(__file__).resolve().parent))
import monitor_day as md
from monitor_store import ROOT,connect,now,read,write,persist,load

RESEARCH_TARGET_SECONDS=60*read(ROOT/"scripts/monitor_limits.json")["research_target_minutes"]
AUDIT_RESERVE_SECONDS=45

def within_research_target(completed,elapsed):
    return completed and 0<=elapsed<=RESEARCH_TARGET_SECONDS

def run_lane(day,name,deadline):
    lane=md.Lane(day,name)
    lane.deadline=deadline
    try:
        lane.prepare()
        lane.recover_parts()
        pending=lane.progress()
        if pending and not day.quota.is_set():
            pending=lane.research(pending)
        persist(lane.db,lane.plan,read(lane.evidence),lane.outstanding,name,str(lane.evidence))
        if lane.blocked or md.split_pending(lane.plan,pending)[0]:
            raise ValueError(f"Still open: {len(pending)}, lacking execution proof: {len(lane.blocked)}")
        return lane.audit_research(pending)
    finally:
        if name==md.TV:
            day.tv_finished.set()
        lane.db.close()

def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("--root",type=Path,required=True)
    ap.add_argument("--resume-tv",action="store_true")
    ap.add_argument("--include-regulation",action="store_true")
    ap.add_argument("--index-from",type=Path)
    args=ap.parse_args()
    started=time.monotonic()
    start=now()
    root=args.root.resolve()
    production=ROOT/"logs/cron"
    if args.resume_tv:
        if args.include_regulation or not (root/"days"/start.date().isoformat()/"day.json").is_file():
            raise ValueError("Resume requires today's existing TV checkpoint")
    elif root==production or not root.is_relative_to(ROOT/"logs/qa"):
        raise ValueError("Fresh measurements must be isolated in logs/qa")
    mode="live" if args.resume_tv and root==production else "dry"
    day=md.Day(root,start,mode)
    if day.receipt.exists():
        raise ValueError("Already published; use a separate measurement folder")
    output=day.folder/("measurement_"+start.strftime("%H%M%S")+".json")
    timing=dict(start=start.isoformat(),kind="resume" if args.resume_tv else "fresh",lanes={},failures={},
                limit_seconds=RESEARCH_TARGET_SECONDS,completed=False,within_limit=False,publication=False)
    write(output,timing)
    try:
        if not args.resume_tv:
            if (day.folder/"day.json").exists():
                raise ValueError("Choose a new directory for each fresh run")
            # Read-only copy of the real local index; no attempts or today's search evidence are imported.
            cache=production
            if args.index_from:
                cache=args.index_from.resolve()
                if not cache.is_relative_to(ROOT/"logs/qa") or cache==root:
                    raise ValueError("Use another test directory for the persistent index")
                timing["previous_index"]=str(cache)
            source=sqlite3.connect((cache/"monitor.sqlite3").resolve().as_uri()+"?mode=ro",uri=True)
            dest=sqlite3.connect(day.database)
            try:
                source.backup(dest)
                with dest:
                    dest.execute("DELETE FROM attempts")
            finally:
                source.close()
                dest.close()
        day.job=md.prepare_day(root,day.folder,start,mode,published_logs=production)
        if not args.resume_tv:
            md.stage(day.folder,day.job["stamp"],"model",root=str(day.root),output=str(day.folder/"model.json"))
        model=read(day.folder/"model.json")
        day.model,day.effort=model["model"],model["effort"]
        lanes=[md.TV,md.REG] if args.include_regulation else [md.TV]
        deadline=start+timedelta(seconds=RESEARCH_TARGET_SECONDS-AUDIT_RESERVE_SECONDS)
        with ThreadPoolExecutor(max_workers=len(lanes)) as pool:
            runs={pool.submit(run_lane,day,l,deadline):l for l in lanes}
            for future in as_completed(runs):
                name=runs[future]
                try:
                    timing['lanes'][name]=dict(future.result(),seconds=round(time.monotonic()-started,3))
                except Exception as exc:
                    timing['failures'][name]=str(exc)[:1400]
                write(output,timing)
        timing['completed']=not timing['failures'] and len(timing['lanes'])==len(lanes) and not any(v['deferred'] for v in timing['lanes'].values())
    except Exception as exc:
        timing['failures']['setup']=str(exc)[:1200]
    elapsed=time.monotonic()-started
    timing['elapsed_seconds']=round(elapsed,3)
    timing['end']=now().isoformat()
    timing['within_limit']=within_research_target(timing['completed'],elapsed)
    write(output,timing)
    print(load(output))
    return 0 if timing['within_limit'] else 2

if __name__=="__main__":
    sys.exit(main())
