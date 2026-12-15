"""Isolated evidence-backed article preparation. Only the coordinator merges completed rows."""
import concurrent.futures as futures
import json
import re
from collections import Counter
from urllib.parse import urlsplit
from monitor_store import canonical,read,write,load,digest,now

OTHER="기타 항목"
MAIN=("신규 발표 확인 사항","간접 서비스","AI 규제 동향")
GRADES=("상","중","하")
BATCH=8
BROKEN=re.compile(r"\?{2,}|\ufffd")

def broken_item(item):
    return item.get("section") not in MAIN+(OTHER,) or bool(BROKEN.search(str(item)))

def pending_candidates(ev):
    cited={s["url"] for item in ev["items"] if not broken_item(item)
            for s in item.get("sources",[]) if s.get("url")}
    return [c for c in ev["discovery_candidates"] if not c.get("basis_urls") or
        BROKEN.search(c.get("reason","")) or
        (c["decision"]=="include" and not any(u in cited for u in [c["url"]]+c["basis_urls"]))]

def required(row,key):
    v=row.get(key)
    if not isinstance(v,str) or not v.strip():
        raise ValueError("missing "+key)
    return v.strip()

def url_list(values):
    if not isinstance(values,list) or not values or any(not isinstance(u,str) or
            urlsplit(u).scheme not in ("http","https") or not urlsplit(u).netloc for u in values):
        raise ValueError("supply inspected URLs")
    return list(dict.fromkeys(values))

def article(c,record,lane):
    """No editorial decision, quote, grade or verification is inferred by the controller."""
    if BROKEN.search(str(record)):
        raise ValueError("Damaged text. Save Korean JSON directly as UTF-8 without a Python stdin pipe.")
    result=dict(c)
    action=required(record,"decision")
    reason=required(record,"reason")
    basis=url_list(record.get("basis_urls") or c.get("basis_urls"))
    result.update(decision=action,reason=reason,basis_urls=basis)
    if action=="exclude":
        code=required(record,"reason_code")
        if code not in ("no_material_change","out_of_scope","pure_promotion","unsupported"):
            raise ValueError("invalid exclusion code")
        result["reason_code"]=code
        if record.get("transfer_to")=="regulation":
            if code!="out_of_scope" or lane!="tv":
                raise ValueError("only TV scope exclusions can be handed to regulation")
            result["transfer_to"]="regulation"
        if code=="no_material_change":
            result["compared_facts"]=required(record,"compared_facts")
            if not any(canonical(u)!=canonical(c['url']) for u in basis):
                raise ValueError("duplicate needs an earlier source")
        return result,None,None
    if action=="unverified":
        result.update(verification="unverified",verification_urls=[],reason_code="pending_verification",
                      verification_gap=required(record,"verification_gap"))
        return result,None,None
    if action!="include" or c['decision']!="include" or c["verification"] not in ("official","major_media","corroborated"):
        raise ValueError("do not promote unverified sources")
    url_list(c.get("verification_urls"))
    section=required(record,"section")
    if section not in MAIN+(OTHER,) or (lane=="tv" and section==MAIN[2]) or (lane=="regulation" and section==MAIN[1]):
        raise ValueError("wrong report section")
    title=required(record,"title")
    if "\n" in title or "\r" in title or "**" in title or title.startswith("["):
        raise ValueError("plain item title required")
    novelty=record.get("novelty","new")
    refs=record.get("prior_refs",[])
    if novelty not in ("new","follow_up","missed") or not isinstance(refs,list) or (novelty=="follow_up" and not refs):
        raise ValueError("invalid novelty or missing prior_refs")
    for r in refs:
        required(r,"report")
        required(r,"title")
    result["reason_code"]=novelty
    sources=record.get("sources") or [dict(url=c["url"],locator=required(record,"locator"),facts=[required(record,"fact")])]
    if not isinstance(sources,list):
        raise ValueError("sources must be an array")
    for s in sources:
        required(s,"locator")
        url_list([s["url"]])
        if not isinstance(s.get("facts"),list) or not s["facts"] or any(not isinstance(x,str) or not x.strip() for x in s["facts"]):
            raise ValueError("missing verified facts")
    if not any(s["url"] in [c["url"]]+basis for s in sources):
        raise ValueError("item must cite the assigned candidate or its basis")
    item=dict(section=section,title=title,novelty=novelty,prior_refs=refs,delta=reason,
              grade_change_reason=record.get("grade_change_reason",""),sources=sources,insights=record.get("insights",[]))
    if not isinstance(item["insights"],list) or any(not isinstance(r,dict) for r in item["insights"]):
        raise ValueError("insights must be an array of objects")
    if section==OTHER:
        rel,imp=required(record,"relevance"),required(record,"importance")
        if rel not in GRADES or imp not in GRADES or "하" not in (rel,imp) or item["insights"]:
            raise ValueError("other items need a low grade and no insights")
        summary=required(record,"summary")
        if "\n" in summary or "\r" in summary:
            raise ValueError("one line summary required")
        links=" ".join(f"[{s.get('name') or urlsplit(s['url']).hostname}]({s['url']})" for s in sources)
        body=f"   - 요약: 관련성 {rel}·중요도 {imp} - {summary}\n   - 출처: {links}"
    else:
        body=required(record,"body").strip("\n")
        body="   "+body.lstrip()
        if not item["insights"] or re.search(r"(?m)^[ \t]*(?:#|\d+\. )",body) or any(s["url"] not in body for s in sources):
            raise ValueError("main item needs a single complete body with citations and insights")
    return result,item,body

def format_fragment(body):
    """Normalize Markdown syntax only. Never invent a date, status, label, or claim."""
    lines=[]
    nested=False
    for raw in body.splitlines():
        line=raw.strip()
        if not line.startswith("- "):
            lines.append(raw.rstrip())
            continue
        line=re.sub(r"\]\(<(https?://[^\s<>]+)>\)",r"](\1)",line)
        field=line[2:].split(":",1)[0].strip()
        if field=="출처" and line.startswith("- 출처:"):
            value=line.split(":",1)[1].strip()
            links=re.split(r"\s+;\s+",value)
            if all(re.fullmatch(r"https?://\S+",u) for u in links):
                value="\n     - ".join(f"[{urlsplit(u).hostname}]({u})" for u in links)
            if value.startswith("[") and "](http" in value:
                lines.extend(["   - 출처","     - "+value])
                nested=True
                continue
        if field in ("내용","인사이트","전략적 의도","출처"):
            nested=True
            lines.append("   "+line)
        else:
            if field in ("상태","분류","발표 시점","TV 관련 이유","관련성","중요도","이전 보도 대비 변경",
                         "등급 변경 이유","관할","진행 단계","시행/적용 시점","영향 범주","대표 이미지"):
                nested=False
            lines.append(("     " if nested else "   ")+line)
    return "\n".join(lines)

def append_bodies(text,parts):
    """Add new, approved fragments without rewriting existing editorial changes."""
    for section in MAIN+(OTHER,):
        rows=[r for r in parts if r["section"]==section]
        if not rows:
            continue
        match=re.search(r"^## "+section+r"[ \t]*\n(.*?)(?=^## |\Z)",text,re.M|re.S)
        if not match:
            raise ValueError("Missing section "+section)
        body=match[1].strip()
        if body in ("해당 없음","- 해당 없음"):
            body=""
        titles=set(re.findall(r"(?m)^\d+\.\s+\*\*(.+?)\*\*",body))
        for row in rows:
            title=row["title"]
            original=row["body"]
            formatted=original if section==OTHER else format_fragment(original)
            if title in titles:
                # Migrate an untouched older fragment once. Keep later writer edits intact.
                marker="**"+title+"**\n"
                body=body.replace(marker+original+"\n\n",marker+formatted+"\n\n",1)
                if body.endswith(marker+original):
                    body=body[:-len(original)]+formatted
                continue
            body=(body+"\n\n" if body else "")+f"{len(titles)+1}. **{title}**\n"+formatted
            titles.add(title)
        text=text[:match.start(1)]+"\n"+body+"\n\n"+text[match.end(1):]
    return text

class Editor:
    def __init__(self,lane,folder):
        self.lane=lane
        self.folder=folder
        self.home=folder/"edits"
        self.hash=digest(folder/"input.json")
        self.evpath=folder/"evidence.json"
        self.trace=folder/f"events_{lane.stamp}_all.jsonl"
        self.catalog=self.home/"catalog.json"
        self.attempts=Counter()
        self.errors={}

    def save_packet(self,path,rows):
        compact=[]
        for c in rows:
            compact.append(dict(id=len(compact)+1,url=c["url"],title=c["title"][:180],
                  published_at=c.get("published_at"),reason=c.get("reason","")[:360],
                  decision=c["decision"],verification=c["verification"],basis_urls=c.get("basis_urls",[]),
                  prior_error=self.errors.get(canonical(c['url']),"")))
            self.attempts[canonical(c['url'])]+=1
        write(path/"editor.json",dict(input_sha256=self.hash,lane=self.lane.name,rows=compact,
            basis=self.lane.job["basis"],run_end=self.lane.job["run_end"],event_index=str(self.lane.day.database),
            history=str(self.lane.history),catalog=str(self.catalog),output=str(path/"decisions.jsonl")))

    def call(self,path,number,seconds):
        from monitor_day import stage
        prompt=(f"Read only the assigned editorial packet {path/'editor.json'} first, then docs/editorial_review.md. "
            f"Process each assigned id. Save each decision immediately in {path/'decisions.jsonl'} only. "
            "Append UTF-8 JSON lines with [IO.File]::AppendAllText. Never pipe Korean code to python stdin. "
            f"Time budget {seconds} seconds. Do not write a report or handoff. Reply CHECKPOINT.")
        return stage(path,self.lane.stamp,"pass",seconds+15,attempt=number,model=self.lane.day.model,
                     seconds=seconds,prompt=prompt,compact=True)

    def collect(self,path,ev):
        from monitor_draft import append_trace
        packet=read(path/"editor.json")
        if packet["input_sha256"]!=self.hash or packet["lane"]!=self.lane.name:
            raise ValueError("Editorial packet belongs to another run")
        rows={r["id"]:r for r in packet["rows"]}
        append_trace(self.trace,path/self.trace.name)
        assigned={canonical(r["url"]) for r in rows.values()}
        remaining={canonical(c["url"]):c for c in pending_candidates(ev) if canonical(c["url"]) in assigned}
        titles={(x["section"],x["title"]) for x in ev["items"]}
        output=path/"decisions.jsonl"
        lines=load(output).splitlines() if output.exists() else ()
        for line in reversed(lines):
            try:
                rec=json.loads(line.lstrip("\ufeff"))
                if type(rec["id"]) is not int:
                    continue
                row=rows[rec["id"]]
                key=canonical(row["url"])
            except (ValueError,KeyError,TypeError):
                continue
            if key not in remaining:
                continue
            try:
                c=remaining[key]
                updated,item,body=article(c,rec,self.lane.name)
                damaged=[x for x in ev["items"] if broken_item(x) and
                         any(s.get("url")==c["url"] for s in x.get("sources",[]))]
                if item:
                    identity=(item["section"],item["title"])
                    if identity in titles and not any((x["section"],x["title"])==identity for x in damaged):
                        raise ValueError("existing title: compare duplicate vs distinct event")
                    titles.add(identity)
                    ev["items"].append(item)
                    ev.setdefault("editorial_parts",[]).append(dict(section=item["section"],title=item["title"],body=body))
                # Quarantine only after a fresh explicit decision for the same source.
                for old in damaged:
                    ev.setdefault("superseded_items",[]).append(old)
                    ev["items"].remove(old)
                c.update(updated)
                del remaining[key]
            except (KeyError,TypeError,ValueError,AttributeError) as exc:
                self.errors[key]=str(exc)[:180]
        write(self.evpath,ev)
        write(self.folder/"checkpoint.json",ev)
        write(path/"imported.json",dict(remaining={k:self.errors.get(k,"missing decision") for k in remaining}))

    def prepare(self,ev,deadline):
        """Two assignments per URL across restarts, never cut a report to the first N items."""
        previous=sorted(self.home.glob("[0-9]*/editor.json"))
        if len(pending_candidates(ev))<=BATCH and not previous:
            return
        for packet in previous:
            path=packet.parent
            info=read(packet)
            if info["input_sha256"]!=self.hash:
                raise ValueError("Changed editorial input")
            self.attempts.update(canonical(r['url']) for r in info["rows"])
            if not (path/"imported.json").exists():
                self.collect(path,ev)
            self.errors.update(read(path/"imported.json")["remaining"])
        number=max((int(p.parent.name) for p in previous),default=0)
        write(self.catalog,[dict(url=c["url"],title=c["title"]) for c in ev["discovery_candidates"]])
        limit=3 if self.lane.name=="tv" else 2
        active={}
        with futures.ThreadPoolExecutor(max_workers=limit) as pool:
            while True:
                busy={k for _,keys in active.values() for k in keys}
                remaining=pending_candidates(ev)
                ready=[r for r in remaining if canonical(r["url"]) not in busy and self.attempts[canonical(r["url"])]<2]
                ready.sort(key=lambda c:(self.attempts[canonical(c["url"])],urlsplit(c["url"]).netloc,c["title"]))
                while ready and len(active)<limit and not self.lane.day.quota.is_set():
                    seconds=min(480,int((deadline-now()).total_seconds())-180)
                    if seconds<60:
                        break
                    rows=ready[:BATCH]
                    while len(rows)>1 and sum(len(json.dumps(r,ensure_ascii=False)) for r in rows)>11000:
                        rows.pop()
                    del ready[:len(rows)]
                    number+=1
                    path=self.home/f"{number:04d}"
                    self.save_packet(path,rows)
                    keys=[canonical(c["url"]) for c in rows]
                    active[pool.submit(self.call,path,number,seconds)]=(path,keys)
                self.lane.update("editing",remaining=len(remaining),items=len(ev["items"]),active=len(active))
                if not active:
                    break
                done,_=futures.wait(active,return_when=futures.FIRST_COMPLETED)
                for future in done:
                    path,keys=active.pop(future)
                    try:
                        if future.result()==75:
                            self.lane.day.block_quota()
                    except (RuntimeError,TimeoutError,OSError) as exc:
                        self.errors.update({k:str(exc)[:180] for k in keys})
                    self.collect(path,ev)
