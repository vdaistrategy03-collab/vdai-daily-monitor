"""Windows daily split workflow. Only the coordinator can assemble and publish."""
from __future__ import annotations
import argparse
import concurrent.futures as futures
from collections import defaultdict
import copy
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import threading
import time
from datetime import datetime, timedelta, timezone

sys.path.insert(0, str(Path(__file__).resolve().parent))
from monitor_store import (KST,FMT,ROOT,SCRIPTS,OK,ARRAYS,now,load,read,write,digest,canonical,
    entries,task_key,fresh,connect,index_history,targets,apply_triage,prepare_changes,persist,save_triage)
from monitor_resolution import reconcile,attempts,project_gaps,gap_handoff,disclose,MAX_ASSIGNMENTS
from monitor_store import reuse_checked_articles
from monitor_compact import build_rows,decode
from monitor_originals import OriginalQueue
from monitor_draft import Draft,describe,selected,entity_name

PENDING="별도 조사 중. 확인된 결과는 오전 9시 전까지 반영합니다."
LATE="오전 9시 발송분에 반영할 규제 조사 결과를 확정하지 못했습니다. 미완료 범위는 다음 조사에서 이어서 확인합니다."
SECTIONS=("요약","신규 발표 확인 사항","간접 서비스","AI 규제 동향","기타 항목","확인했으나 업데이트가 없었던 곳","불확실성 및 검증 공백")
BUCKETS=("priority_rss_media priority_official emerging_entrants indirect_ai_services lang_en_global lang_ko lang_zh_cn lang_ja "
         "lang_mon_in_hi_pt_es lang_wed_de_fr_it_tr lang_fri_zh_tw_id_vi_th_ar ai_tier1_t1_t5 ai_tier2_weekly "
         "ai_p0_daily ai_p0_full_weekly ai_p1_daily ai_p1_full_weekly ai_p2_signal_daily ai_p2_full_monthly "
         "failed_fallbacks event_calendar_monthly event_active_search").split()
SNAPSHOTS=("failed_sources","emerging_watch","event_calendar","active_event_windows")
REG="regulation"
TV="tv"
PS=["powershell.exe","-NoProfile","-ExecutionPolicy","Bypass","-File"]
LOCK=threading.Lock()


def log(path,line):
    with LOCK, Path(path).open("a",encoding="utf-8") as out:
        out.write(line+"\n")


def phase_at(at):
    """KST wall clock, independent of process restarts."""
    minute=at.hour*60+at.minute
    return "research" if minute<520 else "compose" if minute<532 else "publish" if minute<540 else "closed"


def invoke(script,args,seconds=300,allowed=(0,)):
    if seconds<=0:
        raise TimeoutError("Stage deadline reached")
    cmd=PS+[str(SCRIPTS/script)]+list(map(str,args))
    proc=subprocess.Popen(cmd,cwd=ROOT,stdout=subprocess.PIPE,stderr=subprocess.PIPE,
                          creationflags=subprocess.CREATE_NO_WINDOW)
    try:
        out,err=proc.communicate(timeout=seconds)
    except subprocess.TimeoutExpired:
        if proc.poll() is None:
            subprocess.run(["taskkill.exe","/PID",str(proc.pid),"/T","/F"],capture_output=True,timeout=15)
        proc.communicate(timeout=10)
        raise TimeoutError(f"{script} exceeded its deadline")
    if proc.returncode not in allowed:
        detail=(err or out).decode("utf-8","replace").strip()[:2000]
        raise RuntimeError(f"{script} exit {proc.returncode}: {detail}")
    return proc.returncode


def stage(folder,stamp,action,timeout=300,**params):
    folder.mkdir(parents=True,exist_ok=True)
    request=folder/(action+".request.json")
    write(request,dict(action=action,directory=str(folder),stamp=stamp,**params))
    return invoke("monitor_stage.ps1",["-RequestPath",request],timeout,
                  (0,2,75,124) if action=="pass" else (0,))


def section(text,title):
    match=re.search(r"^## "+re.escape(title)+r"[ \t]*\n(.*?)(?=^## |\Z)",text,re.M|re.S)
    if not match:
        raise ValueError("Missing report section "+title)
    return match[1].strip()


def empty(body):
    return body.strip() in ("","해당 없음","- 해당 없음")


def assemble(tv,reg=None,*,late=False,remaining=0):
    prefix=tv.split("## 요약",1)[0]
    content={name:section(tv,name) for name in SECTIONS}
    if content[SECTIONS[3]]!=PENDING:
        raise ValueError("Expected the TV-only regulatory placeholder")
    if reg is None:
        if late:
            content[SECTIONS[3]]=LATE
    else:
        extra={name:section(reg,name) for name in SECTIONS}
        def titles(text):
            return {t.strip() for t in re.findall(r"^\d+\.\s+\*\*(.+?)\*\*",text,re.M)}
        def sources(text):
            return {canonical(url) for name in SECTIONS[1:5] for url in
                    re.findall(r"(?<!!)\[[^\]\n]+\]\((https?://[^\s)]+)\)",section(text,name))}
        if titles(tv)&titles(reg) or sources(tv)&sources(reg):
            raise ValueError("Duplicate event across drafts")
        if not empty(extra[SECTIONS[2]]):
            raise ValueError("Unexpected indirect service in regulation draft")
        content[SECTIONS[3]]=extra[SECTIONS[3]]
        for name in (SECTIONS[1],SECTIONS[4]):
            if not empty(extra[name]):
                base="" if empty(content[name]) else content[name]+"\n\n"
                count=len(titles(base))
                content[name]=base+re.sub(r"^(\d+)\. (?=\*\*)",lambda m:f"{int(m[1])+count}. ",extra[name],flags=re.M)
        for name in SECTIONS[-2:]:
            parts=[s for s in (content[name],extra[name]) if not empty(s)]
            content[name]="\n".join(parts) or "해당 없음"
        if remaining:
            gap=f"- AI 규제 원문 {remaining}건은 확인이 끝나지 않아 다음 조사로 이월했습니다. 규제 결과는 확인된 범위에 한합니다."
            content[SECTIONS[-1]]=(content[SECTIONS[-1]]+"\n" if not empty(content[SECTIONS[-1]]) else "")+gap
        if not empty(extra[SECTIONS[3]]) or not empty(extra[SECTIONS[1]]):
            if all(empty(section(tv,k)) for k in SECTIONS[1:3]):
                content["요약"]=extra["요약"]
            elif len(content["요약"].splitlines())<3 and extra["요약"].startswith("- "):
                content["요약"]+="\n"+extra["요약"].splitlines()[0]
    return prefix+"\n\n".join("## "+name+"\n\n"+content[name] for name in SECTIONS)+"\n"


def fields(block):
    return dict(re.findall(r"^([a-z_0-9.]+)=(.*)$",block.replace("\r",""),re.M))


def handoff(plan,ev,prior,answer):
    """Compute dates from the frozen plan. Never grant another lane's completion."""
    previous=fields(prior)
    supplied=fields(answer)
    if not all(name in supplied for name in SNAPSHOTS):
        raise ValueError("Missing final snapshot lines in COVERAGE_HANDOFF_V1")
    grouped=defaultdict(list)
    for c in plan["checks"]:
        grouped[c["bucket"]].append(c["window"])
    for row in ev["coverage"]:
        if row.get("bucket")=="failed_fallbacks" and row.get("window"):
            grouped["failed_fallbacks"].append(row["window"])
    deferred={c["bucket"] for c in plan.get("deferred_sources",[])}
    gaps=plan.get("terminal_gaps",[])
    deferred.update(g['bucket'] for g in gaps)
    supplied['failed_sources']=gap_handoff(supplied['failed_sources'],previous.get('failed_sources','none'),gaps)
    end=plan["run_end_kst"]
    lines=["COVERAGE_HANDOFF_V1","run_end_kst="+end]
    for key in BUCKETS:
        last=previous.get("bucket."+key,"none").split("last_completed_end_kst=")[-1]
        window="none"
        if (plan["lane"]==REG)!=key.startswith("ai_") or key in deferred:
            status="NOT_RUN"
        elif not grouped[key]:
            status="NOT_DUE"
        else:
            found=[r for r in ev["coverage"] if r.get("bucket")==key]
            if not found:
                raise ValueError("Missing coverage "+key)
            window=min(grouped[key])
            status="FALLBACK_PASS" if any(r["status"]=="fallback_success" for r in found) else "PASS"
            last=end
        lines.append(f"bucket.{key}={status};attempt_window={window};last_completed_end_kst={last}")
    lines.extend(key+"="+supplied[key] for key in SNAPSHOTS)
    return "\n".join(lines+["END_COVERAGE_HANDOFF",""])


def combine_handoffs(tv,reg,prior="",tv_prior=""):
    base=fields(tv)
    if reg:
        supplemental=fields(reg)
        if base["run_end_kst"]!=supplemental["run_end_kst"]:
            raise ValueError("Different lane dates")
        base.update({key:value for key,value in supplemental.items() if key.startswith("bucket.ai_")})
        for name in ("failed_sources","emerging_watch"):
            items={}
            for part in (supplemental[name],base[name]):
                for entry in part.split(";"):
                    if entry and entry!="none":
                        key=entry.partition("|")[0]
                        if name=="failed_sources" and key in items and items[key].split("|")[-1]<entry.split("|")[-1]:
                            continue
                        items[key]=entry
            base[name]=";".join(items.values()) or "none"
    if not reg and prior:
        # A TV-only release must keep unresolved regulatory failures verbatim.
        owned={r.split("|")[0] for r in fields(tv_prior).get("failed_sources","none").split(";")}
        carry={r.split("|")[0]:r for r in fields(prior).get("failed_sources","none").split(";")
               if r and r!="none" and r.split("|")[0] not in owned}
        carry.update({r.split("|")[0]:r for r in base["failed_sources"].split(";") if r and r!="none"})
        base["failed_sources"]=";".join(carry.values()) or "none"
    return "\n".join(["COVERAGE_HANDOFF_V1"]+[key+"="+v for key,v in base.items()]+["END_COVERAGE_HANDOFF",""])


def scope_plan(plan,lane):
    # Legacy input stays byte-for-byte intact. Each scoped copy pins its own hash.
    p=copy.deepcopy(plan)
    p["lane"]=lane
    p["checks"]=[c for c in p["checks"] if c["bucket"].startswith("ai_")==(lane==REG)]
    urls={u for c in p["checks"] for u in c["source_urls"]}
    p["source_snapshots"]=[s for s in p["source_snapshots"] if s["url"] in urls]
    if lane==REG:
        p["feeds"]=[]
        p["pending_candidates"]=[]
    p["followups"]=[f for f in p["followups"] if f.get("lane",TV)==lane]
    return p


def project_legacy(ev,old,lane):
    # Keep TV discoveries even when they came from a regulatory query.
    ev["coverage"]=[r for r in old["coverage"] if r.get("bucket","").startswith("ai_")==(lane==REG) and r.get("status") in OK]
    for key in ("discovery_candidates","followups","fallbacks"):
        ev[key]=[r for r in old[key] if r.get("lane",REG if r.get("bucket","").startswith("ai_") else TV)==lane]
    if lane==TV:
        ev["feed_triage"]=old["feed_triage"]


def history_item(row):
    p,s,t,b,u=row
    def grade(k):
        match=re.search(k+r"[: ]+([상중하])",b)
        return match[1] if match else ""
    return dict(report=p,section=s,title=t,body=b,urls=json.loads(u),relevance=grade("관련성"),
                importance=grade("중요도"),entity_candidate=entity_name(t))


def history_for_validation(db,history,ev,report):
    """Resolve older references/URL collisions without expanding every model prompt."""
    revision=db.execute("SELECT value FROM metadata WHERE key='revision'").fetchone()
    if not revision or revision[0]!=history["published_commit"]:
        raise ValueError("Published index and pinned history differ")
    known={(i["report"],i["title"]) for i in history["items"]}
    result=dict(history,items=list(history["items"]))
    def include(rows):
        for row in rows:
            if (row[0],row[2]) not in known:
                result["items"].append(history_item(row))
                known.add((row[0],row[2]))
    for item in ev["items"]:
        for prior in item["prior_refs"]:
            include(db.execute("SELECT * FROM events WHERE path=? AND title=?",(prior["report"],prior["title"])))
        include(db.execute("SELECT * FROM events WHERE title=?",(item["title"],)))
    for url in set(re.findall(r"(?<!!)\[[^\]\n]+\]\((https?://[^\s)]+)\)",report)):
        include(db.execute("SELECT * FROM events WHERE rowid IN (SELECT id FROM event_urls WHERE url=?)",(canonical(url),)))
    return result


def indexed_history(db,revision,cutoff):
    since="new_features/"+(cutoff-timedelta(days=90)).date().isoformat()
    until="new_features/"+(cutoff+timedelta(days=1)).date().isoformat()
    reports=[r[0] for r in db.execute("SELECT path FROM reports WHERE path>=? AND path<? ORDER BY path",(since,until))]
    items=[history_item(row) for row in db.execute("SELECT * FROM events WHERE path>=? AND path<? ORDER BY path",(since,until))]
    return dict(revision=revision,reports=reports,items=items)


def verified_legacy(root,date,tip):
    for path in sorted(root.glob(f"checkpoint_{date}_*.json"),reverse=True):
        checkpoint=read(path)
        stamp=path.stem[11:]
        if checkpoint["published_commit"]!=tip or checkpoint["no_publish"]:
            continue
        if all((root/f"{key}_{stamp}.json").exists() and digest(root/f"{key}_{stamp}.json")==checkpoint[key+"_hash"] for key in ("history","discovery")):
            return stamp
    return None


def prepare_day(root,folder,at,mode,published_logs=None):
    date=at.date().isoformat()
    stamp=at.strftime("%Y-%m-%d_%H-%M-%S")
    context=folder/"day.json"
    if context.exists():
        job=read(context)
        if job["mode"]!=mode:
            raise ValueError("Use a separate directory for a dry run")
        if digest(folder/"history.json")!=job["history_hash"]:
            raise ValueError("Pinned history changed")
        db=connect(root/"monitor.sqlite3")
        try:
            revision=db.execute("SELECT value FROM metadata WHERE key='revision'").fetchone()
            if not revision or revision[0]!=job["tip"]:
                index_history(db,job["tip"])
        finally:
            db.close()
        return job
    stage(folder,stamp,"basis",output=str(folder/"basis.json"))
    basis=read(folder/"basis.json")
    if basis["basis"][:10]>=date:
        raise ValueError("Current or later report already exists upstream. Refusing overwrite.")
    db=connect(root/"monitor.sqlite3")
    try:
        legacy=verified_legacy(root,date,basis["tip"])
        index_history(db,basis["tip"])
        if legacy:
            stamp=legacy
            shutil.copyfile(root/f"history_{stamp}.json",folder/"history.json")
        else:
            write(folder/"index.json",indexed_history(db,basis["tip"],at))
            invoke("build_report_history.ps1",["-RepoRoot",ROOT,"-Revision",basis["tip"],"-RunEndKst",at.strftime(FMT),
                "-OutputPath",folder/"history.json","-LogDir",published_logs or root,"-IndexedHistory",folder/"index.json"])
        history=read(folder/"history.json")
        if history["published_commit"]!=basis["tip"]:
            raise ValueError("History does not match remote revision")
        job=dict(stamp=stamp,mode=mode,legacy=legacy,run_end=history["run_end_kst"],basis=basis["basis"],
                 tip=basis["tip"],history_hash=digest(folder/"history.json"))
        write(context,job)
        return job
    finally:
        db.close()


def merge_part(ev,part,tasks):
    # Per-packet private files. Only the coordinator reconciles shared state.
    requested={(t["id"],t.get("mode")) for t in tasks}
    allowed_entries={t["id"] for t in tasks if t["kind"]=="entry"}
    new=defaultdict(list)
    for row in part["coverage"]:
        calendar=row.get("mode")=="state" and row.get("plan_id")=="event_activation"
        if row.get("status") not in OK or (not row.get("result_urls") and not calendar) or not row.get("result") or not row.get("query_or_url"):
            continue
        key=(row.get("plan_id"),row.get("mode"))
        if key not in requested and (row.get("feed_id"),None) not in requested:
            continue
        if key[1]=="source" and not row.get("source_reviews"):
            continue
        if row.get("plan_id"):
            row["check_id"]=row["plan_id"]
        new[(row.get("plan_id"),row.get("mode"),row.get("feed_id"))].append(row)
    for key,group in new.items():
        old=[r for r in ev["coverage"] if (r.get("plan_id"),r.get("mode"),r.get("feed_id"))==key]
        if key[1]=="search":
            saved={r["query_or_url"]:r for r in old+group if r.get("query_or_url") and " | " not in r["query_or_url"]}
            group=list(saved.values())+[r for r in group if " | " in r["query_or_url"]]
        elif key[1]=="source":
            updated={a['url'] for r in group for a in r['source_reviews']}
            for prior in old:
                retained=[a for a in prior.get('source_reviews',[]) if a['url'] not in updated]
                if retained:
                    group.append(dict(prior,source_reviews=retained))
        ev["coverage"]=[r for r in ev["coverage"] if r not in old]+group
    seen={key for group in ev["feed_triage"] for key in group["entry_ids"]}
    for group in part["feed_triage"]:
        ids=set(group["entry_ids"])
        if ids and ids<=allowed_entries and not ids & seen:
            ev["feed_triage"].append(group)
            seen.update(ids)
    for field,key in (("discovery_candidates","url"),("fallbacks","source_url"),("followups","id")):
        def ident(item):
            return canonical(item[key]) if key=="url" else item[key]
        existing={ident(r):r for r in ev[field]}
        for row in part[field]:
            k=ident(row)
            if field=="discovery_candidates" and k in existing:
                old=existing[k]
                if old["decision"]=="include" and row["decision"]!="include":
                    continue
                if row["decision"]=="unverified" and old["decision"]=="exclude":
                    continue
            existing[k]=row
        ev[field]=list(existing.values())


def select_tasks(db,job,lane,pending,plan,limit=30):
    attempts={k:(n,reason,p) for k,n,reason,p in db.execute("SELECT key,n,reason,last_pass FROM attempts WHERE stamp=? AND lane=?",(job["stamp"],lane))}
    checks={c["id"]:c for c in plan["checks"]}
    def order(t):
        n,_,last=attempts.get(task_key(t),(0,"",0))
        changes=checks.get(t["id"],{}).get("changes",{})
        priority=2
        if t.get("mode")=="search" or t["kind"] in ("candidate","followup"):
            priority=0
        elif t["kind"]=="entry" or any(s["status"] in ("changed","due") for s in changes.values()):
            priority=1
        elif "full_" in t["bucket"]:
            priority=3
        return (n,priority,last,task_key(t))
    ordered=sorted(pending,key=order)
    for t in ordered[:limit]:
        changes=checks.get(t["id"],{}).get("changes",{})
        if changes:
            t["changes"]=changes
        n,reason,_=attempts.get(task_key(t),(0,"",0))
        t["prior_attempts"]=n
        if n:
            t["prior_blocker"]=reason[-150:]
            t["retry_method"]="Last attempt. Use a different official site/announcement. Preserve the exact fallback query and reason even with zero results. No repeat search."
    return ordered[:limit]


def split_pending(plan,pending):
    # The regulatory news sweep must finish. A separate review backlog never certifies a source.
    by_id={c["id"]:c for c in plan["checks"]}
    backlog=[t for t in pending if t["kind"]=="check" and t.get("mode")=="source" and
             by_id[t["id"]]["modes"]==["source"] and t["bucket"].startswith("ai_")]
    return [t for t in pending if t not in backlog],backlog


def project_review(plan,ev,pending,previous_handoff=""):
    core,backlog=split_pending(plan,pending)
    if core:
        raise ValueError("Mandatory discovery outstanding")
    ids={t["id"] for t in backlog}
    p=copy.deepcopy(plan)
    p["deferred_sources"]=[c for c in p["checks"] if c["id"] in ids]
    p["checks"]=[c for c in p["checks"] if c["id"] not in ids]
    e=copy.deepcopy(ev)
    e["coverage"]=[row for row in e["coverage"] if row.get("plan_id") not in ids]
    # A successful comparison with an empty published calendar found no update.
    # Keep the raw observation intact, and never infer this from missing history.
    calendar=("event_calendar","active_event_windows")
    if plan.get("lane")==TV and all(re.findall(r"^"+k+r"=(.*)$",previous_handoff.replace("\r",""),re.M)==["none"]
                                    for k in calendar):
        for row in e["coverage"]:
            if (row.get("plan_id")=="event_activation" and row.get("mode")=="state"
                    and row.get("bucket")=="event_active_search" and row.get("status")=="success"
                    and row.get("result_urls")==[] and "history.previous_handoff" in row.get("query_or_url","")
                    and all(k+"=none" in row.get("result","") for k in calendar)):
                row.update(original_status=row["status"],status="no_update")
    return p,e


class Lane:
    def __init__(self,coordinator,name):
        self.day=coordinator
        self.name=name
        self.job=coordinator.job
        self.stamp=self.job["stamp"]
        self.folder=coordinator.folder/name
        self.folder.mkdir(parents=True,exist_ok=True)
        self.db=connect(coordinator.database)
        self.history=self.folder/"history.json"
        self.planfile=self.folder/"discovery.json"
        self.evidence=self.folder/"evidence.json"
        self.trace=self.folder/"search.jsonl"
        self.status=self.folder/"status.json"
        self.manifest=self.folder/"pinned.json"
        self.ready=self.folder/"verified.json"
        self.deadline=coordinator.at(8,40) if name==REG else coordinator.tv_end
        self.compose_end=coordinator.at(8,52) if name==REG else coordinator.tv_end
        self.parallel=4 if name==REG else 3
        self.gaps=[]
        self.blocked=[]
        self.queries=set()
        self.outstanding=[]

    def update(self,state,**info):
        record=dict(lane=self.name,state=state,at=now().isoformat(),**info)
        write(self.status,record)
        log(self.folder/"activity.jsonl",json.dumps(record,ensure_ascii=False))

    def prepare(self,offline_test=False):
        if self.manifest.exists():
            pinned=read(self.manifest)
            if pinned["plan"]!=digest(self.planfile) or pinned["history"]!=digest(self.history):
                raise ValueError("Lane snapshot changed")
            self.plan=read(self.planfile)
            return
        self.update("collecting")
        h=read(self.day.folder/"history.json")
        self.trace.touch()
        if self.job["legacy"]:
            prefix=self.day.root
            raw=prefix/f"discovery_{self.stamp}.json"
            meta=read(prefix/f"checkpoint_{self.stamp}.json")
            if digest(raw)!=meta["discovery_hash"]:
                raise ValueError("Legacy discovery changed")
            plan=scope_plan(read(raw),self.name)
            old=read(prefix/f"evidence_{self.stamp}.json")
            shutil.copyfile(prefix/f"events_{self.stamp}_all.jsonl",self.trace)
        else:
            write(self.history,h)
            write(self.folder/"targets.json",targets(self.db,self.name))
            invoke("build_discovery_inputs.ps1",["-RepoRoot",ROOT,"-HistoryPath",self.history,"-WindowStartKst",self.job["basis"],
                "-RunEndKst",self.job["run_end"],"-OutputPath",self.planfile,"-LogDir",self.day.root,
                "-Lane",self.name,"-TargetStatePath",self.folder/"targets.json"],900 if offline_test else min(900,self.remaining()))
            plan=read(self.planfile)
        if plan["offline"] or plan["run_end_kst"]!=self.job["run_end"] or plan["published_commit"]!=self.job["tip"]:
            raise ValueError("Invalid discovery baseline")
        # Previous unresolved URLs stay with the lane that owns their current plan.
        catalog=load(ROOT/"docs/ai_regulatory_source_catalog.md")
        agency=section(load(ROOT/"docs/monitor_sources.md"),"규제기관")
        def is_reg(url):
            return url!="none" and (url in agency or url in catalog)
        failed=fields(h["previous_handoff"]).get("failed_sources","none")
        failed=";".join(r for r in failed.split(";") if r!="none" and is_reg(r.split("|")[0])==(self.name==REG)) or "none"
        h["previous_handoff"]=re.sub(r"(?m)^failed_sources=.*$",lambda m:"failed_sources="+failed,h["previous_handoff"])
        write(self.history,h)
        reused=prepare_changes(self.db,plan,self.name)
        write(self.planfile,plan)
        ev=fresh(plan,self.planfile)
        if self.job["legacy"]:
            project_legacy(ev,old,self.name)
        existing={r.get("plan_id") for r in ev["coverage"] if r.get("mode")=="source"}
        ev["coverage"].extend(r for r in reused if r["plan_id"] not in existing)
        reused_entries=reuse_checked_articles(self.db,plan,ev,self.name)+apply_triage(self.db,plan,ev)
        write(self.evidence,ev)
        self.plan=plan
        write(self.manifest,dict(plan=digest(self.planfile),history=digest(self.history),
              rss_reused=reused_entries,source_reused=len(reused),legacy=self.job["legacy"]))
        self.update("prepared",rss_reused=reused_entries,source_reused=len(reused))

    def remaining(self):
        return max(0,int((self.deadline-now()).total_seconds()))

    def progress(self):
        output=self.folder/"progress.json"
        stage(self.folder,self.stamp,"progress",input=str(self.planfile),evidence=str(self.evidence),trace=str(self.trace),output=str(output))
        result=read(output)
        self.queries=set(read(self.folder/"executed_queries.json"))
        self.outstanding=result["pending"]
        active,self.gaps,self.blocked=reconcile(self.plan,read(self.evidence),self.outstanding,self.queries,
            attempts(self.db,self.stamp,self.name),self.folder)
        write(self.folder/"resolution.json",dict(active=len(active),gaps=self.gaps,blocked=self.blocked,
              raw_pending=len(self.outstanding),queries=len(self.queries),updated=now().isoformat()))
        self.update("research",pending=len(active),queries=len(self.queries),gaps=len(self.gaps),blocked=len(self.blocked))
        return active

    def task_pass(self,folder,tasks,number,seconds,phase="research",error="",plan=None,ev=None):
        folder.mkdir(parents=True,exist_ok=True)
        plan=plan or self.planfile
        evidence=folder/"evidence.json"
        if phase=="research":
            write(evidence,fresh(self.plan,plan))
        elif not evidence.exists():
            raise ValueError("Missing initialized draft evidence")
        trace=folder/f"events_{self.stamp}_all.jsonl"
        trace.touch()
        packet=folder/f"packet_{number:04d}.json"
        compact=build_rows(self.plan,tasks) if phase=='research' else []
        write(packet,dict(phase=phase,lane=self.name,pass_number=number,tasks=tasks,
            input_path=str(plan),history_path=str(self.history),evidence_path=str(evidence),trace_path=str(trace),
            event_index=str(self.day.database),draft_path=str(folder/"new_features"),validation_error=error,
            run_end_kst=self.job["run_end"],published_basis=self.job["basis"],research_deadline=self.deadline.isoformat(),
            composition_deadline=self.compose_end.isoformat(),
            gaps_path=str(folder/"deferred.json"),prior_evidence=str(self.evidence),
            repair_queue=str(folder/"repair_queue.json") if phase!="research" else "",
            previous_handoff=str(folder/"handoff.txt") if phase!="research" else "",
            instruction="Follow docs/split_monitor.md. Only the current lane and assigned tasks. Save evidence atomically in this folder."))
        prompt=(f"Read the work packet first: {packet}\nThen docs/split_monitor.md and docs/research_runtime.md. "
                f"Phase {phase}, lane {self.name}, limit {seconds} seconds. All work confined to {folder}. "
                "Do not edit the original plans, traces, prior evidence, programs or published files. "
                "Other lanes are independently validated. Record the exact queries and inspected URLs.")
        if compact:
            write(folder/"batch.json",dict(input_path=str(plan),rows={str(i+1):r for i,r in enumerate(compact)},
                    output=str(folder/"notes.txt"),lane=self.name,run_end=self.job["run_end"],basis=self.job["basis"]))
            prompt=(f"Read ONLY this assigned work packet first: {folder/'batch.json'} and docs/compact_research.md. "
                    "It is research phase, use the compact notes contract. The wrapper builds and audits evidence for you. "
                    "Complete every numbered row, save notes after each 3-5, then reply CHECKPOINT. "
                    f"Time budget {seconds}s. Only write your own notes in {folder}.")
        elif phase!="research":
            prompt+=(f"\nTV regulatory placeholder must be exactly: {PENDING}\n" if self.name==TV else
                     "\nRegulatory supplement: never insert the TV placeholder. Write only substantiated regulation items.\n")
            prompt+=("Use the existing draft and evidence_path, including prepared articles. Check repair_queue for ALL outstanding tasks. "
                     "Read small slices of the saved item titles to reconcile coverage and merge duplicate events with all sources. "
                     "Use UTF-8 script files; never pipe Korean through PowerShell to Python stdin. "
                     "When an input title is damaged, use the already verified original article and its URL to repair the display text. "
                     "Preserve all previous items, candidate decisions, followups and reviews unless individually correcting them. "
                     "Complete entity decisions and new followups. Update the existing handoff from its four snapshot lines. "
                     "Finish the dated report even if some candidates are unavailable. Resolve included candidates, named entities and "
                     "all concrete errors. Do not replace item evidence with the research input. The controller adds terminal_gaps "
                     "and preserves failed_sources. These limitations are already handled. Do not retry them or use them as no_update. "
                     "Never publish or claim success yourself. Return the handoff only after saving the report and evidence.")
        else:
            prompt+="\nDo not retry an inaccessible link. Use one alternate search per affected URL. Even on no hits, save fallbacks with source_url, exact query_or_url, result, result_urls=[], resolved=false, retry_start_kst, window_end_kst. A required query with no inspectable URL must have a coverage row with result_urls=[] and the exact query. Do not invent URLs. Use UTF-8 files."
        return stage(folder,self.stamp,"pass",seconds+15,attempt=number,model=self.day.model,
                     seconds=seconds,prompt=prompt,compact=bool(compact))

    def recover_parts(self):
        # Idempotent import of atomically saved results after a process restart.
        for folder in sorted((self.folder/"work").glob("[0-9]*")):
            if (folder/"imported").exists():
                continue
            packets=list(folder.glob("packet_*.json"))
            if not packets:
                continue
            packet=read(packets[0])
            if not Path(packet["evidence_path"]).is_file():
                continue
            self.import_part(folder,packet["tasks"],int(folder.name))

    def import_part(self,folder,tasks,number):
        evidence=read(self.evidence)
        trace=folder/f"events_{self.stamp}_all.jsonl"
        if trace.exists():
            with self.trace.open("ab") as out,trace.open("rb") as src:
                for line in src:
                    if line.endswith(b"\n"):
                        out.write(line)
        message=folder/f"last_message_{self.stamp}_attempt_{number}.txt"
        reason=load(message)[:600] if message.exists() else "Process stopped before checkpoint"
        try:
            fragment=read(folder/"evidence.json")
            decode(self.plan,tasks,fragment,folder/"notes.txt")
            if (folder/"notes.txt").exists():
                write(folder/"decoded.json",fragment)
            if not all(isinstance(fragment.get(k),list) for k in ARRAYS):
                raise ValueError("Malformed work arrays")
            merge_part(evidence,fragment,tasks)
            write(self.evidence,evidence)
        except (ValueError,KeyError,TypeError,AttributeError,FileNotFoundError) as exc:
            reason=f"Invalid packet output retained for repair: {exc}"
        with self.db:
            for task in tasks:
                self.db.execute("UPDATE attempts SET reason=? WHERE stamp=? AND lane=? AND key=? AND last_pass=?",
                    (reason,self.stamp,self.name,task_key(task),number))
        write(folder/"imported",reason)

    def research(self,pending):
        stalls=0
        originals=OriginalQueue(self,pending)
        if originals.apply():
            pending=self.progress()
        work=self.folder/"work"
        work.mkdir(exist_ok=True)
        number=max((int(p.name) for folder in (work,self.folder/"reading")
                    for p in folder.glob("[0-9]*") if p.name.isdigit()),default=0)
        first=number
        # Refill a free slot immediately. Never assign a target twice while it is in flight.
        active={}
        with futures.ThreadPoolExecutor(max_workers=self.parallel) as pool:
            while pending or active:
                core,backlog=split_pending(self.plan,pending)
                busy={task_key(t) for _,tasks,_ in active.values() for t in tasks}
                # TV always has three slots. Lend spare capacity to original reviews after TV finishes.
                limit=self.parallel if self.name!=REG or self.day.tv_finished.is_set() else 2
                while (len(active)<limit and not self.day.quota.is_set()
                       and stalls<3 and number-first<120 and self.remaining()>45):
                    # A required search already in flight should not idle an otherwise free slot.
                    available=[t for t in core if task_key(t) not in busy]
                    if not available and self.name==REG and self.remaining()>=55 and stalls<2:
                        available=[t for t in backlog if task_key(t) not in busy and not originals.holds(t)]
                        daily=[t for t in available if "_full_" not in t["bucket"]]
                        if daily:
                            available=daily
                        elif not available or len(active)<max(1,limit-1):
                            pages=originals.next_batch(busy)
                            if pages:
                                available=pages
                    if not available:
                        break
                    number+=1
                    readings=available[0]["kind"]=="original"
                    tasks=available if readings else select_tasks(self.db,self.job,self.name,available,self.plan,30)
                    family=tasks[0].get("mode",tasks[0]["kind"])
                    tasks=[t for t in tasks if t.get("mode",t["kind"])==family]
                    # Leave space for the paths, timing and evidence instructions in the packet.
                    while len(tasks)>1 and len(json.dumps(tasks,ensure_ascii=False,indent=1))>14500:
                        tasks.pop()
                    busy.update(task_key(t) for t in tasks)
                    folder=(self.folder/"reading" if readings else work)/f"{number:04d}"
                    with self.db:
                        for task in tasks:
                            self.db.execute("""INSERT INTO attempts VALUES(?,?,?,1,'interrupted',?)
                                ON CONFLICT(stamp,lane,key) DO UPDATE SET n=n+1,last_pass=excluded.last_pass""",
                                (self.stamp,self.name,task_key(task),number))
                    seconds=min(480,self.remaining())
                    run=originals.run if readings else self.task_pass
                    active[pool.submit(run,folder,tasks,number,seconds)]=(folder,tasks,number)
                if not active:
                    break
                # TV may release its slots while a long regulatory document is still being read.
                waiting_for_tv=self.name==REG and limit<self.parallel and len(pending)>len(busy)
                finished,_=futures.wait(active,timeout=3 if waiting_for_tv else None,
                                         return_when=futures.FIRST_COMPLETED)
                if not finished:
                    continue
                update_progress=False
                for future in finished:
                    folder,tasks,idx=active.pop(future)
                    try:
                        code=future.result()
                        if code==75:
                            self.day.block_quota()
                    except Exception as exc:
                        self.update("packet_failed",packet=idx,error=str(exc))
                    if tasks[0]["kind"]=="original":
                        originals.import_pages(folder,tasks)
                    else:
                        self.import_part(folder,tasks,idx)
                        update_progress=True
                advanced=originals.apply()
                if advanced:
                    update_progress=True
                if not update_progress:
                    continue
                after=self.progress()
                stalls=stalls+1 if not advanced and len(after)>=len(pending) else 0
                pending=after
                persist(self.db,self.plan,read(self.evidence),self.outstanding,self.name,str(self.evidence))
        return pending

    def review_inputs(self,pending):
        previous=read(self.history)["previous_handoff"] if self.name==TV else ""
        plan,ev=project_review(self.plan,read(self.evidence),pending,previous)
        project_gaps(plan,ev,self.gaps,self.queries)
        return plan,ev

    def audit_research(self,pending):
        plan,ev=self.review_inputs(pending)
        folder=self.folder/'research_audit'
        write(folder/'input.json',plan)
        ev["discovery_input_sha256"]=digest(folder/'input.json')
        write(folder/'evidence.json',ev)
        invoke("validate_discovery_evidence.ps1",["-InputPath",folder/'input.json',
            "-EvidencePath",folder/'evidence.json',"-HistoryPath",self.history,"-TracePath",self.trace,
            "-Scope",self.name,"-ResearchOnly"],seconds=120)
        required={q for c in self.plan["checks"] for q in c.get("required_queries",[])}
        if required-self.queries:
            raise ValueError(f"{len(required-self.queries)} required searches missing in actual tool events")
        limited=defaultdict(int)
        for gap in self.gaps:
            limited[gap["reason"]]+=1
        data=dict(lane=self.name,checked_at=now().isoformat(),gaps=len(self.gaps),deferred=len(pending),
              required_queries=len(required),limitations=dict(limited),
              queries=len(self.queries),entries=len(entries(plan)),checks=len(self.plan["checks"]),
              hash=digest(folder/'evidence.json'),plan=digest(folder/'input.json'))
        if (self.folder/"original_progress.json").is_file():
            data["pages"]=read(self.folder/"original_progress.json")
            if data["pages"]["remaining"]:
                raise ValueError(f'Original review still open on {data["pages"]["remaining"]} pages')
        write(folder/'checked.json',data)
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO reviewed_today VALUES(?,?,?,?,?,?)",
                (self.name,self.job['run_end'],self.job['tip'],str(folder),data['plan'],data['hash']))
        self.update("research_checked",**{k:v for k,v in data.items() if k!="lane"})
        return data

    def compose(self,pending):
        plan,ev=self.review_inputs(pending)
        draft=Draft(self,plan,ev)
        folder,draft_input,evidence,trace=draft.folder,draft.plan,draft.evfile,draft.trace
        h=draft.history
        err=draft.state.get("error","")
        if not draft.blocked() and not self.day.quota.is_set():
            self.update("editing",deferred=len(pending),items=len(draft.ev["items"]))
            draft.prepare()
        for _ in range(4):
            if draft.blocked():
                self.update("repair_blocked",attempt=draft.state["attempt"],error=err,
                            detail="동일 오류 또는 무진행 반복 중단. 초안과 근거 보존. "+err[:420])
                return
            seconds=min(1200,int((self.compose_end-now()).total_seconds())-15)
            if seconds<=20 or self.day.quota.is_set():
                break
            attempt=draft.begin()
            self.update("composing",attempt=attempt,deferred=len(pending),error=err)
            try:
                feedback=(err+"\n"+describe(draft.issues)).strip()
                code=self.task_pass(folder,[],attempt,seconds,"repair" if err else "compose",feedback,draft_input,draft.ev)
                if code==75:
                    draft.state["in_flight"]=False
                    draft.save()
                    self.day.block_quota()
                    return
                if code!=0:
                    raise RuntimeError(f"Composition exit {code}")
                draft.refresh()
                report=selected(draft.reports,draft.date)
                if draft.issues:
                    raise ValueError(describe(draft.issues))
                answer=load(folder/f"last_message_{self.stamp}_attempt_{attempt}.txt")
                final=draft.ev
                hand=handoff(plan,final,h["previous_handoff"],answer)
                write(folder/"handoff.txt",hand)
                # The dated draft is authoritative. Validate both copies after mirroring it.
                shutil.copyfile(report,report.parent/"latest.md")
                disclose(report,report.parent/'latest.md',self.gaps)
                if self.name==REG and PENDING in load(report):
                    raise ValueError("Regulatory supplement still has a placeholder")
                if self.name==REG and pending and "미완료" not in section(load(report),SECTIONS[-1]):
                    raise ValueError("Describe outstanding regulation source reviews under verification gaps as 미완료")
                if self.name==REG and any(s in load(report) for s in ("규제 전체 완료","규제 전수 확인 완료")) and pending:
                    raise ValueError("Unfinished reviews cannot be declared complete")
                cutoff=re.search(r"^- 기준 시각:\s*(.+)$",load(report),re.M)
                if not cutoff or self.job["run_end"]!=cutoff[1].strip():
                    raise ValueError("Report time does not match frozen input")
                comparison=folder/"comparison.json"
                write(comparison,history_for_validation(self.db,h,final,load(report)))
                files=[report,report.parent/"latest.md",evidence,folder/"handoff.txt",trace,draft_input,self.history,comparison]
                hashes={str(p):digest(p) for p in files}
                stage(folder,self.stamp,"validate",timeout=max(1,min(600,(self.compose_end-now()).total_seconds())),
                    lane=self.name,handoff=str(folder/"handoff.txt"),run_end=self.job["run_end"],input=str(draft_input),
                    evidence=str(evidence),history=str(comparison),trace=str(trace))
                if any(digest(p)!=sha for p,sha in hashes.items()):
                    raise ValueError("Validated inputs changed during verification")
                write(self.ready,dict(report=str(report),hashes=hashes,deferred=len(pending),gaps=len(self.gaps),verified_at=now().isoformat()))
                draft.state.update(in_flight=False,error="",blocked=False)
                draft.save_queue()
                draft.save()
                self.update("verified",deferred=len(pending),gaps=len(self.gaps))
                return
            except Exception as exc:
                err=draft.fail(exc)
                self.update("repair_needed",attempt=attempt,error=err,remaining=len(draft.issues))
        self.update("repair_blocked" if draft.blocked() else "unverified",error=err or "Deadline reached")

    def run(self):
        try:
            if self.ready.is_file():
                verified(self.folder)
                return
            if self.name==REG and now()>=self.compose_end:
                self.update("deadline",detail="규제 검증 마감. 마지막 완료 시각 유지")
                return
            if self.name==REG and now()>=self.deadline and not self.manifest.exists():
                self.update("deadline",detail="규제 조사 마감. 마지막 완료 시각 유지")
                return
            self.prepare()
            self.recover_parts()
            pending=self.progress()
            if pending and self.remaining()>45:
                pending=self.research(pending)
            core,_=split_pending(self.plan,pending)
            persist(self.db,self.plan,read(self.evidence),self.outstanding,self.name,str(self.evidence))
            if self.blocked:
                self.update("needs_evidence",pending=len(pending),blocked=len(self.blocked),gaps=len(self.gaps),
                        reason="Attempt cap reached without proof. No automatic repeats.")
                return
            if core:
                self.update("quota" if self.day.quota.is_set() else "incomplete",pending=len(pending),
                    reason="deadline" if self.remaining()<=45 else "no progress or retry budget")
                return
            if self.name==TV:
                self.day.tv_finished.set()
            self.compose(pending)
        finally:
            self.db.close()


def verified(folder):
    folder=Path(folder).resolve()
    manifest=read(folder/"verified.json")
    if not all(Path(p).resolve().is_relative_to(folder) and digest(p)==sha for p,sha in manifest["hashes"].items()):
        raise ValueError("Validated lane files changed")
    if manifest["report"] not in manifest["hashes"]:
        raise ValueError("Unverified draft")
    return Path(manifest["report"]),manifest["deferred"]


def validation_records(folder):
    prefixes=("Coverage handoff validation passed","Report format validation passed.",
              "Report evidence validation passed","Discovery evidence validation passed:")
    rows=load(folder/"control.log").splitlines()
    records=[]
    for prefix in prefixes:
        match=next((line for line in reversed(rows) if line.startswith(prefix)),None)
        if not match:
            raise ValueError(f"Missing completed validator in {folder.name}: {prefix}")
        records.append(match)
    return records


def combined_evidence(tv,reg=None):
    out=copy.deepcopy(tv)
    for followup in out["followups"]:
        followup["lane"]=TV
    if reg:
        out["terminal_gaps"]=out.get("terminal_gaps",[])+reg.get("terminal_gaps",[])
        for name in ARRAYS:
            if name=="followups":
                out[name].extend(dict(f,lane=REG) for f in reg[name])
            else:
                out[name].extend(reg[name])
    return out


class Day:
    def __init__(self,root,at,mode):
        self.root=Path(root).resolve()
        self.date=at.date().isoformat()
        self.folder=self.root/"days"/self.date
        self.folder.mkdir(parents=True,exist_ok=True)
        self.mode=mode
        self.database=self.root/"monitor.sqlite3"
        self.quota=threading.Event()
        self.tv_finished=threading.Event()
        self.tv_end=min(self.at(16,0),max(self.at(9,15),at+timedelta(hours=2)))
        self.receipt=self.folder/"publication.json"
        self.status=self.root/"monitor_status.json"
        self.control=self.folder/"coordinator.log"

    def at(self,hour,minute):
        return datetime.fromisoformat(self.date).replace(hour=hour,minute=minute,tzinfo=KST)

    def report_status(self,status,detail):
        result=dict(report_date=self.date,status=status,detail=detail,updated_at_utc=now().astimezone(timezone.utc).isoformat(),
                    run_log=str(self.control),retry_after_utc="",lanes={})
        for lane in (TV,REG):
            state=self.folder/lane/"status.json"
            if state.exists():
                result["lanes"][lane]=read(state)
        if self.quota.is_set():
            result["retry_after_utc"]=read(self.folder/"cooldown.json")["until"]
        write(self.status,result)
        if status in ("failed","quota_blocked","incomplete","unpublished"):
            log(self.root/"alerts.jsonl",json.dumps(result,ensure_ascii=False))

    def block_quota(self):
        with LOCK:
            until=(now()+timedelta(minutes=max(1,int(os.environ.get("CODEX_QUOTA_COOLDOWN_MINUTES",360))))).isoformat()
            write(self.folder/"cooldown.json",dict(until=until))
            write(self.root/"quota.json",dict(until=until))
            self.quota.set()

    def publish(self,include_reg,late=False):
        tv,_=verified(self.folder/TV)
        reg=None
        gap=0
        if include_reg:
            reg,gap=verified(self.folder/REG)
            if now()>=self.at(9,0) or datetime.fromisoformat(read(self.folder/REG/"verified.json")["verified_at"])>=self.at(8,52):
                raise TimeoutError("Regulation release deadline passed")
        kind="combined" if include_reg else "tv_late" if late else "tv"
        stamp=self.job["stamp"]
        lines=["evidence_contract=1","discovery_contract=1","release="+kind,"source_run="+stamp]
        for lane in ([TV,REG] if include_reg else [TV]):
            lines.extend(validation_records(self.folder/lane/"draft"))
        folder=self.folder/("release_"+kind)
        out=folder/"new_features"
        out.mkdir(parents=True,exist_ok=True)
        result=assemble(load(tv),load(reg) if reg else None,late=late,remaining=gap)
        name=reg.name if reg and tv.stem==self.date and reg.stem!=self.date else tv.name
        write(out/name,result)
        write(out/"latest.md",result)
        hand=combine_handoffs(load(self.folder/TV/"draft/handoff.txt"),
            load(self.folder/REG/"draft/handoff.txt") if include_reg else None,
            read(self.folder/"history.json")["previous_handoff"],read(self.folder/TV/"history.json")["previous_handoff"])
        ev=combined_evidence(read(self.folder/TV/"draft/evidence.json"),
            read(self.folder/REG/"draft/evidence.json") if include_reg else None)
        write(folder/"handoff.txt",hand)
        write(folder/"evidence.json",ev)
        previous=read(self.receipt) if self.receipt.exists() else None
        expected=previous["tip"] if previous else self.job["tip"]
        deadline=self.at(9,0) if include_reg else self.at(16,15)
        ack=folder/"pushed.json"
        sha=digest(out/name)
        if not ack.exists():
            stage(folder,self.job["stamp"],"publish",timeout=min(600,max(1,(deadline-now()).total_seconds())),
                tip=expected,deadline=deadline.isoformat(),hash=sha,output=str(ack),dry_run=self.mode=="dry")
        if self.mode=="dry":
            ack_data=dict(tip=expected,sha256=sha)
        else:
            ack_data=read(ack)
            if ack_data["sha256"]!=sha:
                raise ValueError("Publication acknowledgement mismatch")
        # Atomic export for the existing published-history reader. Keep original legacy files intact.
        release_stamp=self.date+"_"+now().strftime("%H-%M-%S")
        if release_stamp==stamp or (self.root/f"run_{release_stamp}.log").exists():
            release_stamp=(now()+timedelta(seconds=1)).strftime("%Y-%m-%d_%H-%M-%S")
        if self.mode!="dry":
            write(self.root/f"last_message_{release_stamp}_attempt_1.txt",hand)
            write(self.root/f"evidence_{release_stamp}.json",ev)
            published=[line for line in load(folder/"control.log").splitlines()
                       if line.startswith("[") and line.endswith(("] Publish completed.","] No report changes to publish."))]
            if not published:
                raise ValueError("Missing publisher completion record")
            lines.append(published[-1])
            lines.append(now().strftime("[%Y-%m-%d %H:%M:%S +09:00] Finished with exit code 0."))
            write(self.root/f"run_{release_stamp}.log","\n".join(lines)+"\n")
            db=connect(self.database)
            try:
                with db:
                    if include_reg:
                        db.execute("DELETE FROM metadata WHERE key='missed:regulation'")
                    else:
                        start=read(self.folder/TV/"discovery.json")["window_start_kst"]
                        db.execute("INSERT OR IGNORE INTO metadata VALUES('missed:regulation',?)",(min(start,self.job["basis"]),))
                for lane in ([TV,REG] if include_reg else [TV]):
                    path=self.folder/lane
                    persist(db,read(path/"discovery.json"),read(path/"draft/evidence.json"),
                        read(path/"progress.json")["pending"],lane,str(path/"draft/evidence.json"),published=True)
            finally:
                db.close()
            write(self.root/"last_successful_terra.json",dict(model=self.model,effort=self.effort,validated_at=now().isoformat()))
        write(self.receipt,dict(**ack_data,kind=kind,issued_at=now().isoformat(),regulation_deferred=gap,
                                outstanding_gaps=len(ev.get("terminal_gaps",[])),
                                report=name,source_run=stamp,release_stamp=release_stamp,mode=self.mode))
        self.report_status("published" if self.mode!="dry" else "validated_draft",kind)

    def publish_ready(self):
        if not (self.folder/TV/"verified.json").exists():
            return
        if self.receipt.exists() and read(self.receipt)["kind"]!="tv":
            return
        ready=(self.folder/REG/"verified.json").exists()
        if ready and now()<self.at(9,0):
            try:
                self.publish(True)
                return
            except Exception as exc:
                log(self.control,now().isoformat()+" Regulation merge held: "+str(exc))
                if (self.folder/"release_combined/pushed.json").exists():
                    raise
                # The independent TV result is still eligible. Record the failure separately.
                log(self.root/"alerts.jsonl",json.dumps(dict(report_date=self.date,
                    status="regulation_release_failed",detail=str(exc)),ensure_ascii=False))
        closed=now()>=self.at(8,52)
        if not self.receipt.exists() or closed:
            self.publish(False,late=closed)

    def run(self,prepare_only=False):
        if self.receipt.exists() and read(self.receipt)["kind"] in ("combined","tv_late"):
            return 0
        # A verified report can be retried without a new model lookup or another research pass.
        # publish_ready still enforces cutoffs, signed-off file hashes and the remote tip.
        ready=(self.folder/TV/"verified.json").exists()
        closed=now()>=self.at(8,52)
        complete=ready and (closed or (self.folder/REG/"verified.json").exists())
        if not prepare_only and complete and (now()<self.at(16,0) or self.receipt.exists()):
            self.job=prepare_day(self.root,self.folder,now(),self.mode)
            selected=read(self.folder/"model.json")
            self.model,self.effort=selected["model"],selected["effort"]
            self.publish_ready()
            return 0 if self.receipt.exists() else 2
        if (self.root/"quota.json").exists() and datetime.fromisoformat(read(self.root/"quota.json")["until"])>now():
            return 75
        if not prepare_only and now()>=self.at(16,0):
            return 0 if self.receipt.exists() else 2
        self.job=prepare_day(self.root,self.folder,now(),self.mode)
        self.control=self.folder/"coordinator.log"
        self.report_status("running","TV 우선 조사 및 별도 규제 확인")
        names=[TV,REG]
        if not prepare_only:
            stage(self.folder,self.job["stamp"],"model",root=str(self.root),output=str(self.folder/"model.json"))
            selected=read(self.folder/"model.json")
            self.model=selected["model"]
            self.effort=selected["effort"]
        def run_lane(name):
            lane=Lane(self,name)
            if prepare_only:
                try:
                    lane.prepare(offline_test=True)
                    lane.progress()
                finally:
                    lane.db.close()
            else:
                lane.run()
        failure=[]
        with futures.ThreadPoolExecutor(max_workers=2) as pool:
            active={pool.submit(run_lane,lane):lane for lane in names}
            for future in futures.as_completed(active):
                lane=active[future]
                try:
                    future.result()
                except Exception as exc:
                    failure.append(f"{lane}: {exc}")
                    log(self.control,now().isoformat()+" "+failure[-1])
                    write(self.folder/lane/"status.json",dict(lane=lane,state="failed",at=now().isoformat(),error=str(exc)))
                if prepare_only:
                    continue
                if lane==TV:
                    self.tv_finished.set()
                    self.publish_ready()
        if prepare_only:
            if failure:
                raise RuntimeError(" ".join(failure))
            self.report_status("prepared","No model or publication requested")
            return 0
        if self.receipt.exists():
            if read(self.receipt)["kind"]=="tv":
                self.publish_ready()
            return 0
        if self.quota.is_set():
            self.report_status("quota_blocked","Quota cooldown")
            return 75
        tv_status=self.folder/TV/"status.json"
        state=read(tv_status).get("state") if tv_status.exists() else ""
        detail={"repair_blocked":"TV 보고서 같은 오류 반복으로 자동 수정 중단. 초안과 오류 목록 보존",
                "unverified":"TV 보고서 작성·검증 대기. 기존 초안에서 재개"}.get(state,"미완료 조사 보존, 다음 실행에서 재개")
        self.report_status("failed" if failure else "incomplete"," ".join(failure) or detail)
        return 1 if failure else 2


def main():
    ap=argparse.ArgumentParser()
    ap.add_argument("--root",type=Path,required=True)
    ap.add_argument("--prepare-only",action="store_true")
    ap.add_argument("--dry-run",action="store_true")
    args=ap.parse_args()
    day=Day(args.root,now(),"dry" if args.dry_run or args.prepare_only else "live")
    try:
        return day.run(args.prepare_only)
    except Exception as exc:
        log(day.control,now().isoformat()+" "+str(exc))
        day.report_status("failed" if not day.receipt.exists() else "published",str(exc))
        print(str(exc),file=sys.stderr)
        return 1


if __name__=="__main__":
    sys.exit(main())
