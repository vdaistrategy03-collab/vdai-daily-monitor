"""Persistent, per-target research state. Published items and draft leads never mix."""
from __future__ import annotations
import hashlib
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
from urllib.parse import urlsplit, urlunsplit
from datetime import datetime, timedelta, timezone

KST = timezone(timedelta(hours=9))
FMT = "%Y-%m-%d %H:%M KST"
ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
OK = {"success", "fallback_success", "no_update"}
ARRAYS = ("items", "entity_review", "coverage", "fallbacks", "feed_triage", "discovery_candidates", "followups")
SCREEN = re.compile(r"\b(TVs?|television|projector|monitor|OLED|tvOS|webOS|Chromecast|Roku)\b|电视|電視|テレビ|프로젝터|모니터",re.I)


def now():
    return datetime.now(KST)


def load(path):
    raw=Path(path).read_bytes()
    return raw.decode("utf-16" if raw[:2] in (b"\xff\xfe",b"\xfe\xff") else "utf-8-sig").replace("\r\n","\n")


def read(path):
    return json.loads(load(path))


def write(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + ".tmp")
    if not isinstance(value, str):
        value = json.dumps(value, ensure_ascii=False, indent=1)
    with temp.open("w",encoding="utf-8",newline="\n") as out:
        out.write(value)
        out.flush()
        os.fsync(out.fileno())
    os.replace(temp,path)


def digest(path):
    with Path(path).open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest().upper()


def canonical(url):
    parsed = urlsplit(url)
    query = sorted(x for x in parsed.query.split("&") if x and not re.match("^(utm_[^=]*|fbclid|gclid|mc_cid|mc_eid)=",x,re.I))
    return urlunsplit((parsed.scheme,parsed.netloc.lower(),parsed.path.rstrip("/"),"&".join(query),""))


def fingerprint(entry):
    fields = [entry.get(key) for key in ("url","title","summary","categories","published","updated","date_status")]
    return hashlib.sha256(json.dumps(fields, ensure_ascii=False).encode()).hexdigest()


def task_key(t):
    return "|".join((t["kind"],t["id"],t.get("mode","")))


def entries(plan):
    return {e["id"]:e for feed in plan["feeds"] for e in feed["entries"]}


def fresh(plan, path):
    return dict(schema_version=1,run_end_kst=plan["run_end_kst"],published_commit=plan["published_commit"],
                discovery_input_sha256=digest(path), **{key:[] for key in ARRAYS})


def index_history(db, revision, repo=ROOT):
    """Only read Git blobs which changed. Keep all published dates for targeted searches."""
    def git(*args):
        return subprocess.check_output(["git","-C",str(repo),*args],timeout=60).decode("utf-8-sig")
    files={}
    for row in git("-c","core.quotepath=false","ls-tree","-r",revision,"--","new_features").splitlines():
        meta, name = row.split("\t",1)
        if re.fullmatch(r"new_features/\d{4}-\d{2}-\d{2}(?:_.+)?\.md",name):
            files[name]=meta.split()[2]
    old=dict(db.execute("SELECT path,blob FROM reports"))
    changed={k for k in old.keys()|files.keys() if old.get(k)!=files.get(k)}
    with db:
        for name in changed:
            db.execute("DELETE FROM events WHERE path=?",(name,))
            db.execute("DELETE FROM reports WHERE path=?",(name,))
            if name not in files:
                continue
            content=git("cat-file","blob",files[name]).replace("\r\n","\n")
            db.execute("INSERT INTO reports VALUES(?,?)",(name,files[name]))
            for section,body in re.findall(r"^## ([^\n]+)\n(.*?)(?=^## |\Z)",content,re.M|re.S):
                if section not in ("신규 발표 확인 사항","간접 서비스","AI 규제 동향","기타 항목"):
                    continue
                for title,text in re.findall(r"^\d+\.\s+\*\*([^\n]+?)\*\*(.*?)(?=^\d+\.\s+\*\*|\Z)",body,re.M|re.S):
                    urls=[canonical(u) for u in re.findall(r"(?<!!)\[[^\]\n]+\]\((https?://[^\s)]+)\)",text)]
                    db.execute("INSERT INTO events VALUES(?,?,?,?,?)",(name,section,title,text.strip(),json.dumps(urls,ensure_ascii=False)))
        db.execute("INSERT OR REPLACE INTO metadata VALUES('revision',?)",(revision,))
    return len(changed)


def lookup(db, query, offset=0, limit=8):
    if not query.strip():
        raise ValueError("Supply a company, event, model or URL")
    if query.startswith("http"):
        query=canonical(query)
    if offset<0 or not 1<=limit<=8:
        raise ValueError("Invalid history page")
    if len(query)>=3 and db.execute("SELECT 1 FROM sqlite_master WHERE name='event_search'").fetchone():
        term='"'+query.replace('"','""')+'"'
        rows=db.execute("""SELECT path,section,title,body,urls FROM events WHERE rowid IN
            (SELECT rowid FROM event_search WHERE event_search MATCH ?)
            ORDER BY path DESC,title,rowid LIMIT ? OFFSET ?""",(term,limit+1,offset)).fetchall()
    else:
        rows=db.execute("""SELECT path,section,title,body,urls FROM events
          WHERE instr(lower(title),lower(?)) OR instr(lower(body),lower(?)) OR instr(lower(urls),lower(?))
          ORDER BY path DESC,title,rowid LIMIT ? OFFSET ?""",(query,query,query,limit+1,offset)).fetchall()
    return {"next_offset":offset+limit if len(rows)>limit else None,
            "records":[dict(report=p,section=s,title=t,body=b[:450],urls=json.loads(u)[:3]) for p,s,t,b,u in rows[:limit]]}


def connect(path):
    db=sqlite3.connect(path,timeout=30)
    db.execute("PRAGMA journal_mode=WAL")
    db.executescript("""
    CREATE TABLE IF NOT EXISTS reports(path TEXT PRIMARY KEY,blob TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS metadata(key TEXT PRIMARY KEY,value TEXT);
    CREATE TABLE IF NOT EXISTS events(path TEXT,section TEXT,title TEXT,body TEXT,urls TEXT);
    CREATE INDEX IF NOT EXISTS by_report ON events(path);
    CREATE INDEX IF NOT EXISTS by_title ON events(title);
    CREATE TABLE IF NOT EXISTS event_urls(url TEXT,id INTEGER,PRIMARY KEY(url,id));
    CREATE INDEX IF NOT EXISTS by_event_id ON event_urls(id);
    CREATE TRIGGER IF NOT EXISTS url_insert AFTER INSERT ON events BEGIN
       INSERT OR IGNORE INTO event_urls SELECT value,new.rowid FROM json_each(new.urls);
    END;
    CREATE TRIGGER IF NOT EXISTS url_delete AFTER DELETE ON events BEGIN
       DELETE FROM event_urls WHERE id=old.rowid;
    END;
    CREATE VIRTUAL TABLE IF NOT EXISTS event_search USING fts5(title,body,urls,tokenize='trigram');
    CREATE TRIGGER IF NOT EXISTS event_insert AFTER INSERT ON events BEGIN
       INSERT INTO event_search(rowid,title,body,urls) VALUES(new.rowid,new.title,new.body,new.urls);
    END;
    CREATE TRIGGER IF NOT EXISTS event_delete AFTER DELETE ON events BEGIN
       DELETE FROM event_search WHERE rowid=old.rowid;
    END;
    CREATE TABLE IF NOT EXISTS targets(lane TEXT,id TEXT,completed TEXT,retry_from TEXT,reason TEXT,PRIMARY KEY(lane,id));
    CREATE TABLE IF NOT EXISTS attempts(stamp TEXT,lane TEXT,key TEXT,n INTEGER,reason TEXT,last_pass INTEGER,
                                         PRIMARY KEY(stamp,lane,key));
    CREATE TABLE IF NOT EXISTS sources(id TEXT,url TEXT,raw_sha TEXT,text_sha TEXT,modified TEXT,review TEXT,checked TEXT,
                                        PRIMARY KEY(id,url));
    CREATE TABLE IF NOT EXISTS triage(fingerprint TEXT PRIMARY KEY,decision TEXT,reason TEXT,origin TEXT);
    CREATE TABLE IF NOT EXISTS reviewed_today(lane TEXT PRIMARY KEY,end TEXT,tip TEXT,folder TEXT,input_hash TEXT,evidence_hash TEXT);
    CREATE TABLE IF NOT EXISTS leads(lane TEXT,url TEXT,record TEXT,origin TEXT,PRIMARY KEY(lane,url));
    CREATE TABLE IF NOT EXISTS agenda(lane TEXT,id TEXT,record TEXT,PRIMARY KEY(lane,id));
    """)
    with db:
        if not db.execute("SELECT 1 FROM metadata WHERE key='urls_ready'").fetchone():
            db.execute("INSERT OR IGNORE INTO event_urls SELECT j.value,e.rowid FROM events e,json_each(e.urls) j")
            db.execute("INSERT OR REPLACE INTO metadata VALUES('urls_ready','1')")
        if not db.execute("SELECT 1 FROM event_search LIMIT 1").fetchone():
            db.execute("INSERT OR IGNORE INTO event_search(rowid,title,body,urls) SELECT rowid,title,body,urls FROM events")
    return db


def targets(db,lane):
    carry=db.execute("SELECT value FROM metadata WHERE key=?",("missed:"+lane,)).fetchone()
    return {"missed_from":carry[0] if carry else "", "targets":[dict(id=k,completed=end,retry_from=start,reason=r) for k,end,start,r in
                       db.execute("SELECT id,completed,retry_from,reason FROM targets WHERE lane=?",(lane,))]}


def save_triage(db,plan,ev,origin):
    records=entries(plan)
    with db:
        for group in ev["feed_triage"]:
            if group.get("decision") not in ("pure_promotion","out_of_scope"):
                continue
            reviews={r.get("entry_id"):r.get("reason") for r in group.get("entry_reviews",[])}
            ids=group.get("entry_ids",[])
            for key in ids:
                entry=records.get(key)
                reason=reviews.get(key) if len(ids)>1 else group.get("reason")
                if not entry or not reason or not entry["url"] or SCREEN.search(entry["title"]):
                    continue
                db.execute("INSERT OR REPLACE INTO triage VALUES(?,?,?,?)",
                           (fingerprint(entry),group["decision"],reason,group.get("reused_from",origin)))


def apply_triage(db,plan,ev):
    seen={i for group in ev["feed_triage"] for i in group["entry_ids"]}
    count=0
    for key,entry in entries(plan).items():
        if key in seen:
            continue
        match=db.execute("SELECT decision,reason,origin FROM triage WHERE fingerprint=?",(fingerprint(entry),)).fetchone()
        if match:
            ev["feed_triage"].append(dict(entry_ids=[key],decision=match[0],reason=match[1],
                candidate_urls=[],duplicate_of="",reused_from=match[2],content_fingerprint=fingerprint(entry)))
            count+=1
    return count


def reuse_checked_articles(db,plan,ev,lane):
    """Reuse only unchanged articles against the same day's audited result and same Git base."""
    cached=db.execute("SELECT end,tip,folder,input_hash,evidence_hash FROM reviewed_today WHERE lane=?",(lane,)).fetchone()
    if not cached or cached[0][:10]!=plan['run_end_kst'][:10] or cached[0]>plan['run_end_kst'] or cached[1]!=plan['published_commit']:
        return 0
    folder=Path(cached[2])
    try:
        if digest(folder/'input.json')!=cached[3] or digest(folder/'evidence.json')!=cached[4]:
            return 0
        src,old=read(folder/'input.json'),read(folder/'evidence.json')
    except (OSError,ValueError):
        return 0
    prior=entries(src)
    reviews={fingerprint(prior[g["entry_ids"][0]]):g for g in old['feed_triage']
             if len(g['entry_ids'])==1 and g['decision']!='duplicate_entry'}
    candidates={canonical(c['url']):c for c in old['discovery_candidates']}
    seen={i for group in ev['feed_triage'] for i in group['entry_ids']}
    carried={canonical(c['url']):c for c in ev["discovery_candidates"]}
    for item in plan["pending_candidates"]:
        k=canonical(item["url"])
        if k in candidates and candidates[k].get("decision")=='include' and item.get("reason")==candidates[k].get("reason"):
            carried[k]=candidates[k]
    count=0
    for key,entry in entries(plan).items():
        fp=fingerprint(entry)
        r=reviews.get(fp)
        if key in seen or not r or not entry["url"]:
            continue
        linked={canonical(url) for url in r["candidate_urls"]}
        if not linked.issubset(candidates):
            continue
        for url in linked|{canonical(entry['url'])}:
            if url in candidates:
                carried[url]=candidates[url]
        ev['feed_triage'].append(dict(r,entry_ids=[key],reused_from=str(folder),content_fingerprint=fp))
        count+=1
    ev["discovery_candidates"]=list(carried.values())
    return count


def prepare_changes(db,plan,lane):
    prior={}
    for event_id,record in db.execute("SELECT id,record FROM agenda WHERE lane=?",(lane,)):
        event=json.loads(record)
        if event.get("published_origin"):
            prior[event_id]=event
    prior.update({r["id"]:r for r in plan["followups"] if r.get("lane",lane)==lane})
    plan["followups"]=list(prior.values())
    leads={canonical(r["url"]):r for r in plan["pending_candidates"]}
    for url,record in db.execute("SELECT url,record FROM leads WHERE lane=?",(lane,)):
        leads[url]=json.loads(record)
    plan["pending_candidates"]=list(leads.values())
    sources={s["url"]:s for s in plan["source_snapshots"]}
    reused=[]
    due={canonical(f["url"]) for f in plan["followups"] if f["due_kst"]<=plan["run_end_kst"]}
    for check in plan["checks"]:
        if "source" not in check["modes"]:
            continue
        reviews=[]
        check["changes"]={}
        for url in check["source_urls"]:
            snap=sources[url]
            old=db.execute("SELECT raw_sha,text_sha,modified,review,checked FROM sources WHERE id=? AND url=?",(check["id"],url)).fetchone()
            if snap["status"]!="success":
                status="unavailable"
            elif not old:
                status="baseline"
            elif not snap.get("text_sha256") or old[1]!=snap["text_sha256"] or old[2]!=source_version(snap):
                status="changed"
            elif snap["title"]=="PDF original document" and old[0]!=snap["sha256"]:
                status="changed"
            elif old[4]>=plan["run_end_kst"] or canonical(url) in due:
                status="due"
            elif "_full_" in check["bucket"] and json.loads(old[3]).get("full_review") is not True:
                status="due"
            else:
                status="unchanged"
                previous=json.loads(old[3])
                reviews.append(dict(url=url,excerpt=previous["excerpt"],full_review=previous.get("full_review",False),assessment=f"{url} · {old[4]} 검토본과 정규화 본문 및 수정 시각 동일. 기존 검토 근거: "+previous["assessment"],
                                    reused_from=old[4],text_sha256=old[1]))
                if previous.get("page_reviews"):
                    reviews[-1]["page_reviews"]=previous["page_reviews"]
            check["changes"][url]=dict(status=status,previous=old[4] if old else None)
        if reviews and len(reviews)==len(check["source_urls"]):
            reused.append(dict(plan_id=check["id"],check_id=check["id"],bucket=check["bucket"],mode="source",
                        status="no_update",window=check["window"],search_window=check["window"],checked_at_kst=now().strftime(FMT),
                        query_or_url=check["source_urls"][0],result_urls=check["source_urls"],
                        result="현재 수집본 비교 완료. 검토한 본문의 변경 신호 없음. 별도 신규 발표 검색은 독립 수행.",source_reviews=reviews))
    return reused


def source_version(snap):
    return "|".join((snap.get("last_modified",""),snap.get("link_hash",""),snap.get("final_url","")))


def persist(db,plan,ev,pending,lane,origin,*,published=False):
    """A failed target retains its oldest outstanding start, independently of publication."""
    unresolved={t["id"]:t["reason"] for t in pending}
    by_id={}
    for r in ev["coverage"]:
        if r.get("mode")=="source" and r.get("status") in OK and r["status"]!="fallback_success":
            by_id.setdefault(r.get("plan_id"),[]).extend((r,review) for review in r.get("source_reviews",[]))
    snapshots={s["url"]:s for s in plan["source_snapshots"]}
    end=plan["run_end_kst"]
    with db:
        for check in plan["checks"]:
            key=check["id"]
            if key in unresolved:
                db.execute("""INSERT INTO targets VALUES(?,?,'',?,?) ON CONFLICT(lane,id) DO UPDATE SET
                    retry_from=CASE WHEN retry_from='' THEN excluded.retry_from ELSE min(retry_from,excluded.retry_from) END,
                    reason=excluded.reason""",(lane,key,check["window"].split("~")[0],unresolved[key]))
                continue
            db.execute("INSERT OR REPLACE INTO targets VALUES(?,?,?,'','')",(lane,key,end))
            for row,review in by_id.get(key,[]):
                url=review["url"]
                snap=snapshots.get(url)
                if not snap or url not in check["source_urls"] or snap["status"]!="success" or review.get("reused_from"):
                    continue
                # Never turn an unreviewed download or failed fallback into a trusted baseline.
                if not review.get("assessment") or len(review.get("excerpt",""))<20 or not row.get("result_urls"):
                    continue
                if "full_" in check["bucket"] and review.get("full_review") is not True:
                    continue
                if digest(snap["text_path"])!=snap["text_sha256"] or " ".join(review["excerpt"].split()) not in load(snap["text_path"]):
                    continue
                db.execute("INSERT OR REPLACE INTO sources VALUES(?,?,?,?,?,?,?)",
                    (key,url,snap["sha256"],snap["text_sha256"],source_version(snap),json.dumps(review,ensure_ascii=False),end))
        for feed in plan["feeds"]:
            key="feed:"+feed["id"]
            missing=[unresolved[i] for i in [feed["id"]]+[e["id"] for e in feed["entries"]] if i in unresolved]
            if missing:
                db.execute("""INSERT INTO targets VALUES(?,?,'',?,?) ON CONFLICT(lane,id) DO UPDATE SET
                    retry_from=CASE WHEN retry_from='' THEN excluded.retry_from ELSE min(retry_from,excluded.retry_from) END,
                    reason=excluded.reason""",(lane,key,feed.get("window_start_kst",plan["window_start_kst"]),missing[0]))
            else:
                db.execute("INSERT OR REPLACE INTO targets VALUES(?,?,?,'','')",(lane,key,end))
        for item in ev["discovery_candidates"]:
            if not item.get("url"):
                continue
            key=canonical(item["url"])
            if (published and lane=="tv" and item.get("transfer_to")=="regulation"
                    and item.get("decision")=="exclude" and item.get("reason_code")=="out_of_scope"):
                # A cross-lane lead requires its own review. It is never a published topic or watch seed.
                lead=dict(item,decision="unverified",verification="unverified",verification_urls=[],
                          reason_code="pending_verification",transfer_from=lane)
                lead.pop("transfer_to",None)
                db.execute("INSERT OR IGNORE INTO leads VALUES(?,?,?,?)",
                           ("regulation",key,json.dumps(lead,ensure_ascii=False),origin))
            # A completed report retires this day's reviewed leads. Re-discovery, scheduled
            # followups and failed-source windows are independent of the unpublished queue.
            if published and (item["decision"]!="unverified" or end>="2026-12-10 00:00 KST"):
                db.execute("DELETE FROM leads WHERE lane=? AND url=?",(lane,key))
            elif item["decision"]=="include":
                db.execute("INSERT OR REPLACE INTO leads VALUES(?,?,?,?)",(lane,key,json.dumps(item,ensure_ascii=False),origin))
        for event in ev["followups"]:
            if published and event.get("status")=="pending" and event.get("id") and event.get("due_kst") and event.get("url"):
                db.execute("INSERT OR REPLACE INTO agenda VALUES(?,?,?)",(lane,event["id"],json.dumps(dict(event,lane=lane,published_origin=origin),ensure_ascii=False)))
            elif published:
                db.execute("DELETE FROM agenda WHERE lane=? AND id=?",(lane,event["id"]))
    save_triage(db,plan,ev,origin)


if __name__=="__main__":
    import argparse
    parser=argparse.ArgumentParser()
    parser.add_argument("query")
    parser.add_argument("--db",type=Path,default=ROOT/"logs/cron/monitor.sqlite3")
    parser.add_argument("--offset",type=int,default=0)
    args=parser.parse_args()
    db=sqlite3.connect(args.db.resolve().as_uri()+"?mode=ro", uri=True)
    print(json.dumps(lookup(db,args.query,args.offset),ensure_ascii=False))
