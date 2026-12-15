"""Durable draft state and actionable diagnostics shared by normal and retry runs."""
from collections import Counter
import copy
import hashlib
import json
import re
import shutil
from monitor_store import ARRAYS,canonical,digest,load,now,read,write
from monitor_editor import Editor,pending_candidates,append_bodies,broken_item,BROKEN,OTHER,MAIN

MAX_STALLED=3

def append_trace(target,source):
    """Never reset a previous attempt's verified tool events; imports are idempotent."""
    if not source.is_file():
        return
    if not target.exists():
        shutil.copyfile(source,target)
        return
    with target.open("rb") as old:
        seen={hashlib.sha256(s.rstrip(b"\r\n")).digest() for s in old if s.endswith(b"\n")}
    with source.open("rb") as src,target.open("ab") as out:
        for line in src:
            sig=hashlib.sha256(line.rstrip(b"\r\n")).digest()
            if line.endswith(b"\n") and sig not in seen:
                out.write(line)
                seen.add(sig)

def entity_name(title):
    title=title.strip()
    if title.startswith("[") and title.endswith("]"):
        title=title[1:-1].strip()
    return re.split(r"[:：]",title,1)[0].strip()

def normalize_entities(history,ev):
    """Correct old bracketed title parsing without dropping any tracking decisions."""
    aliases={}
    for row in history.get("entity_candidates",[]):
        old=row["candidate"]
        titles=row.get("titles",[])
        names={entity_name(t) for t in titles}
        if old.startswith("[") and names=={old[1:].strip()}:
            aliases[old]=old[1:].strip()
            row["candidate"]=aliases[old]
    for item in history.get("items",[]):
        key=item.get("entity_candidate")
        if key in aliases:
            item["entity_candidate"]=aliases[key]
    for row in ev["entity_review"]:
        if row.get("candidate") in aliases:
            row["candidate"]=aliases[row["candidate"]]
    return aliases

def link_comparisons(ev):
    """Index a URL explicitly compared in prose only if its review is already on record."""
    verified={c["url"] for c in ev["discovery_candidates"]
              if c.get("verification") in ("official","major_media","corroborated")
              and c["url"] in c.get("verification_urls",[])}
    for c in ev["discovery_candidates"]:
        if c.get("decision")!="exclude" or c.get("reason_code")!="no_material_change":
            continue
        prior=re.findall(r"https?://[^\s<>]+",c.get("compared_facts") or "")
        for url in prior:
            if url in verified and canonical(url)!=canonical(c["url"]) and url not in c["basis_urls"]:
                c["basis_urls"].append(url)

def retain_reviewed_leads(plan,ev):
    """Keep the original lead's inspected references, never its inclusion or freshness."""
    leads={r["url"]:r for r in plan.get("pending_candidates",[])}
    for c in ev["discovery_candidates"]:
        if c.get("basis_urls") or c.get("decision")!="unverified" or c.get("verification")!="unverified":
            continue
        lead=leads.get(c["url"])
        if not lead or not c.get("reason") or lead.get("verification") not in ("official","major_media","corroborated"):
            continue
        urls=[u for u in lead.get("basis_urls",[]) if u in lead.get("verification_urls",[])]
        if urls:
            c.update(basis_urls=urls,basis_kind="previous_review",
                     verification_gap="이월된 검토 주소만 보존. 이번 조사에서 확인하지 못함. "+c["reason"])

def selected(folder,date):
    reports=sorted(p for p in folder.glob(date+"*.md") if p.is_file())
    if not reports:
        raise ValueError(f"일자별 보고서 누락. {folder}에 {date}.md 또는 {date}_요약.md 한 개를 저장하세요. 메모만으로 완료할 수 없습니다.")
    if len(reports)>1:
        raise ValueError("일자별 보고서 중복. 최종 파일 한 개만 남기세요. "+", ".join(p.name for p in reports[:6]))
    return reports[0]

def check_evidence(ev,base):
    if not isinstance(ev,dict) or any(not isinstance(ev.get(k),list) for k in ARRAYS):
        raise ValueError("작성 근거 배열이 손상됐습니다.")
    for name in ("schema_version","published_commit","run_end_kst","discovery_input_sha256"):
        if ev.get(name)!=base.get(name):
            raise ValueError("작성 근거의 고정 입력 불일치: "+name)
    for k in ARRAYS:
        if any(not isinstance(r,dict) for r in ev[k]):
            raise ValueError("잘못된 근거 행: "+k)
    def ids(doc):
        return {
            "discovery_candidates":{canonical(c["url"]) for c in doc["discovery_candidates"]},
            "feed_triage":{i for r in doc["feed_triage"] for i in r["entry_ids"]},
            "coverage":{(r.get("plan_id"),r.get("mode"),r.get("feed_id")) for r in doc["coverage"]},
            "fallbacks":{r["source_url"] for r in doc["fallbacks"]},
            "followups":{r["id"] for r in doc["followups"]},
        }
    current=ids(ev)
    for name,previous in ids(base).items():
        if previous-current[name]:
            raise ValueError(f"기존 조사 근거 누락 {name} {len(previous-current[name])}건")
    if base["entity_review"] and not ev["entity_review"]:
        raise ValueError("기존 업체 검토가 사라졌습니다.")
    for row in ev["discovery_candidates"]:
        if row.get("decision") not in ("include","exclude","unverified") or not isinstance(row.get("basis_urls"),list):
            raise ValueError("후보 판정 또는 URL 배열 손상 "+row["url"])
    for r in ev["items"]:
        if not isinstance(r.get("title"),str) or not isinstance(r.get("section"),str) or any(
               not isinstance(r.get(k),list) or any(not isinstance(q,dict) for q in r[k])
               for k in ("sources","insights","prior_refs")):
            raise ValueError("수록 근거의 제목, 출처, 인사이트 또는 이전 보도 목록 손상")
    if base["items"] and not ev["items"] and any(c["decision"]=="include" for c in ev["discovery_candidates"]):
        raise ValueError("수록 후보를 남겨 둔 채 기존 기사 근거를 모두 지웠습니다.")

def report_rows(text):
    for sec in re.finditer(r"^## ([^\n]+)\n(.*?)(?=^## |\Z)",text,re.M|re.S):
        if sec[1].strip() not in MAIN+(OTHER,):
            continue
        for item in re.finditer(r"^\d+\.\s+\*\*([^\n]+?)\*\*(.*?)(?=^\d+\.\s+\*\*|\Z)",sec[2],re.M|re.S):
            yield sec[1].strip(),item[1].strip(),item[2].strip()

def inspect_draft(folder,date,ev,history,lane):
    errors=[]
    report=None
    def issue(code,detail):
        errors.append(dict(code=code,detail=detail))
    try:
        report=selected(folder/"new_features",date)
        text=load(report)
    except ValueError as exc:
        issue("date_file",str(exc))
        text=""
    if text:
        for name in ("요약",*MAIN,OTHER,"확인했으나 업데이트가 없었던 곳","불확실성 및 검증 공백"):
            if not re.search(r"^## "+re.escape(name)+r"[ \t]*$",text,re.M):
                issue("section",name)
        if "DRAFT_PENDING" in text or report.stem.endswith("_초안"):
            issue("unfinished","요약과 항목을 확인하고 실제 내용에 맞는 날짜 파일명으로 확정하세요.")
        if BROKEN.search(text):
            issue("encoding","출력에 손상된 문자가 있습니다. UTF-8로 수정하세요.")
        other=re.search(r"^## 기타 항목[ \t]*\n(.*?)(?=^## |\Z)",text,re.M|re.S)
        if other and other[1].strip() not in ("해당 없음","- 해당 없음") and not re.match(r"1\.\s+\*\*",other[1].strip()):
            issue("other_format","기타 항목은 번호가 있는 3줄 항목 또는 해당 없음. 작업 메모를 넣지 마세요.")
    elif report:
        issue("date_file","일자별 보고서가 비어 있습니다.")
    parsed=list(report_rows(text))
    rows={(s,t):b for s,t,b in parsed}
    items={(r.get("section"),r.get("title")):r for r in ev["items"]}
    if len(rows)!=len(parsed) or len(items)!=len(ev["items"]):
        issue("duplicate_item","같은 섹션과 제목의 기사 또는 근거가 중복되었습니다.")
    included={u for c in ev["discovery_candidates"] if c["decision"]=="include"
              for u in [c["url"]]+c.get("basis_urls",[])}
    for item in ev["items"]:
        if broken_item(item):
            issue("item_encoding",dict(title=item.get("title"),sources=[s.get("url") for s in item.get("sources",[])]))
        elif not any(s.get("url") in included for s in item.get("sources",[])):
            issue("missing_candidate",item["title"])
    entities={}
    prior_items={(i["report"],i["title"]):i for i in history.get("items",[]) if i.get("report") and i.get("title")}
    if lane=="tv":
        for row in history.get("entity_candidates",[]):
            entities[row["candidate"]]=row.get("titles",[])[:2]
    for (section,title),body in rows.items():
        if section!=MAIN[2]:
            entities.setdefault(entity_name(title),[title])
        if (section,title) not in items:
            issue("missing_item",title)
        entry=items.get((section,title),{})
        for source in entry.get("sources",[]):
            if "("+source["url"]+")" not in body:
                issue("missing_citation",dict(title=title,url=source["url"]))
        refs=entry.get("prior_refs",[])
        if entry.get("novelty")=="follow_up" and "이전 보도 대비 변경:" not in body:
            issue("prior_delta",title)
        for prior in refs:
            match=re.search(r"\d{4}-\d\d-\d\d",prior["report"])
            if match and match[0] not in body:
                issue("prior_date",dict(title=title,date=match[0]))
            old=prior_items.get((prior["report"],prior["title"]))
            if old:
                grades=[re.search(label+r"[: ]+([상중하])",body) for label in ("관련성","중요도")]
                if all(grades) and [m[1] for m in grades]!=[old.get("relevance"),old.get("importance")]:
                    if not entry.get("grade_change_reason") or "등급 변경 이유:" not in body:
                        issue("grade_change",dict(title=title,previous=prior["title"]))
        if section==OTHER:
            continue
        if not re.search(r"(?m)^ *- 상태: +\*\*(공식 확인|주요 매체 확인|미확인)\*\*",body):
            issue("status",title)
        if section!=MAIN[2] and not re.search(r"(?m)^ *- 발표 시점: +\d{4}-\d\d-\d\d",body):
            issue("announcement_date",title)
        if not re.search(r"(?m)^ *- 출처 *$",body):
            issue("source_heading",title+" — 출처는 독립된 줄에 쓰고 아래에 링크를 배치하세요.")
        if section==MAIN[1] and not re.search(r"(?m)^ *- TV 관련 이유: +\S",body):
            issue("tv_reason",title)
        intent=re.search(r"^ *- 전략적 의도 *\n(.*?)(?=^ *- 인사이트 *$|\Z)",body,re.M|re.S)
        if intent:
            scenarios=[l for l in intent[1].splitlines() if l.strip()]
            if not 1<=len(scenarios)<=3 or not all(re.match(r"^ {5,}- [^:]+: \S",l) for l in scenarios):
                issue("scenario",title+" — 5칸 들여쓴 '- 시나리오명: 내용' 형태로 1~3개를 작성하세요.")
        reviews={r.get("label"):r for r in entry.get("insights",[])}
        samsung=section!=MAIN[2] and bool(re.match(r"^(Samsung|삼성전자|삼성):",title))
        required={"의미"} if samsung else {"의미","참고할 점","제안"}
        if reviews.keys()!=required:
            issue("insight_labels",dict(title=title,required=sorted(required)))
        if section!=MAIN[2] and not samsung and not intent and all(
                re.search(r"(?m)^ *- "+grade+r": +상 +\(",body) for grade in ("관련성","중요도")):
            issue("scenario",title+" — 상/상 항목의 전략적 의도 누락")
        for label,value in re.findall(r"(?m)^ *- (의미|참고할 점|제안):[ \t]*([^\n]+)",body):
            if label not in reviews:
                issue("insight",title+" / "+label)
            elif len(value.strip())<100 and not str(reviews[label].get("short_reason") or "").strip():
                issue("short_reason",title+" / "+label+" — 짧게 작성해야 한 실제 근거 한계 기록")
    for _,title in sorted(items.keys()-rows.keys()):
        issue("missing_body",title or "제목 누락")
    reviewed={r.get("candidate") for r in ev["entity_review"] if r.get("entity") and r.get("reason") and r.get("decision")}
    for candidate,titles in sorted(entities.items()):
        if candidate not in reviewed:
            issue("entity_review",dict(candidate=candidate,titles=titles))
    for c in pending_candidates(ev):
        code="decision_encoding" if BROKEN.search(c.get("reason","")) else (
            "basis_urls" if not c.get("basis_urls") else "include_not_cited")
        issue(code,dict(url=c["url"],title=c["title"][:125]))
    for c in ev["discovery_candidates"]:
        if c.get("reason_code")=="no_material_change" and (not c.get("compared_facts") or not any(
                canonical(u)!=canonical(c["url"]) for u in c["basis_urls"])):
            issue("duplicate_proof",dict(url=c["url"],title=c["title"][:125]))
    return errors

def describe(issues):
    summary=Counter(r["code"] for r in issues)
    examples={}
    for r in issues:
        examples.setdefault(r["code"],str(r["detail"])[:175])
    return " / ".join(f"{code} {count}건 ({examples[code]})" for code,count in summary.items())[:1600]

def signature(error,issues):
    normalized=re.sub(r"(?:step_\S+|[A-Za-z]:\\[^\r\n]*?\.ps1\s*:\s*\d+|attempt[_ ]\d+)","",error.split("At C:")[0])
    # New timestamps, packet IDs and incidental wording do not count as progress.
    value=sorted((r["code"],str(r["detail"])) for r in issues) if issues else " ".join(normalized.split())[:380]
    return hashlib.sha256(json.dumps(value,ensure_ascii=False).encode("utf-8")).hexdigest()

class Draft:
    def __init__(self,lane,plan,base):
        self.lane=lane
        self.folder=lane.folder/"draft"
        self.folder.mkdir(exist_ok=True)
        self.date=lane.stamp[:10]
        self.plan=self.folder/"input.json"
        self.evfile=self.folder/"evidence.json"
        self.trace=self.folder/f"events_{lane.stamp}_all.jsonl"
        self.statefile=self.folder/"composition.json"
        self.queue=self.folder/"repair_queue.json"
        self.backup=self.folder/"checkpoint.json"
        self.reports=self.folder/"new_features"
        self.reports.mkdir(exist_ok=True)
        self.history=read(lane.history)
        self.manifest=read(lane.manifest)
        if digest(lane.history)!=self.manifest["history"] or digest(lane.planfile)!=self.manifest["plan"]:
            raise ValueError("Pinned inputs changed before composition")
        if self.plan.exists() and read(self.plan)!=plan:
            raise ValueError("Draft plan changed. Existing draft preserved; check the pinned inputs.")
        if not self.plan.exists():
            write(self.plan,plan)
        write(self.folder/"deferred.json",plan["deferred_sources"])
        self.binding=digest(self.plan)
        base["discovery_input_sha256"]=self.binding
        self.base=base
        self.state=read(self.statefile) if self.statefile.exists() else {}
        if self.state and (self.state["input"]!=self.binding or self.state["history"]!=self.manifest["history"]):
            raise ValueError("Draft checkpoint belongs to another snapshot")
        self.state.update(input=self.binding,history=self.manifest["history"])
        self.state.setdefault("attempt",max((int(m[1]) for p in self.folder.glob("packet_*.json")
                if (m:=re.fullmatch(r"packet_(\d+)\.json",p.name))),default=0))
        self.ev=self.restore()
        normalize_entities(self.history,self.ev)
        retain_reviewed_leads(plan,self.ev)
        link_comparisons(self.ev)
        append_trace(self.trace,lane.trace)
        write(self.evfile,self.ev)
        write(self.backup,self.ev)
        if self.state.get("in_flight"):
            self.issues=inspect_draft(self.folder,self.date,self.ev,self.history,self.lane.name)
            self.fail(RuntimeError("이전 작성이 중단돼 저장된 초안과 근거에서 이어갑니다."))
        self.save()

    def restore(self):
        for path in (self.evfile,self.backup):
            if not path.exists():
                continue
            try:
                saved=read(path)
                check_evidence(saved,self.base)
                if path==self.evfile and self.backup.exists():
                    check_evidence(saved,read(self.backup))
                return saved
            except (ValueError,KeyError,TypeError,AttributeError):
                if path==self.evfile:
                    shutil.copyfile(path,self.folder/("invalid_"+now().strftime("%H%M%S%f")+".json"))
        if self.evfile.exists() or self.backup.exists():
            raise ValueError("Incompatible draft evidence. Existing files retained, no automatic reset.")
        return copy.deepcopy(self.base)

    def save(self):
        write(self.statefile,self.state)

    def materialize(self):
        """Start from the writer's actual text, not a blank file after each retry."""
        approved={(r["section"],r["title"]) for r in self.ev["items"]}
        inserted=set(self.state.get("inserted",[]))
        def key(row):
            return row["section"]+"\n"+row["title"]
        parts=[r for r in self.ev.get("editorial_parts",[])
               if (r["section"],r["title"]) in approved and key(r) not in inserted]
        if not parts:
            return
        reports=list(self.reports.glob(self.date+"*.md"))
        if len(reports)>1:
            return
        if reports:
            report=reports[0]
            text=load(report)
        else:
            report=self.reports/(self.date+("_초안" if any(p["section"]!=OTHER for p in parts) else "")+".md")
            end=self.lane.job["run_end"]
            from monitor_day import PENDING,SECTIONS
            text=("# 일간 TV 모니터링 리포트\n\n- 실행일: "+self.date+"\n- 실행 시각: "+end+
                  "\n- 실행 방식: 자동(Codex)\n- 기준 시각: "+end+"\n- 검색 구간: "+self.lane.job["basis"]+" ~ "+end+"\n\n")
            for name in SECTIONS:
                value="해당 없음"
                if name=="요약":
                    value="DRAFT_PENDING"
                elif name==MAIN[2] and self.lane.name=="tv":
                    value=PENDING
                text+=f"## {name}\n\n{value}\n\n"
        try:
            rendered=append_bodies(text,parts)
        except ValueError:
            return  # The writer receives the incomplete section list in repair_queue.
        if text!=rendered or not report.exists():
            write(report,rendered)
            write(self.reports/"latest.md",rendered)
        self.state["inserted"]=sorted(inserted.union(map(key,parts)))
        self.save()

    def prepare(self):
        editor=Editor(self.lane,self.folder)
        editor.prepare(self.ev,self.lane.compose_end)
        self.materialize()
        self.issues=inspect_draft(self.folder,self.date,self.ev,self.history,self.lane.name)
        self.save_queue()

    def save_queue(self):
        write(self.queue,dict(issues=self.issues,counts=dict(Counter(x["code"] for x in self.issues)),
              previous_error=self.state.get("error",""),attempt=self.state["attempt"],items=len(self.ev["items"]),
              blocked=self.state.get("blocked",False),remaining_candidates=len(pending_candidates(self.ev))))

    def revision(self):
        files=[self.evfile,self.folder/"handoff.txt",*sorted(self.reports.glob("*.md"))]
        return {p.name:digest(p) for p in files if p.is_file()}

    def blocked(self):
        return bool(self.state.get("blocked")) and self.state.get("revision")==self.revision()

    def begin(self):
        if not self.blocked() and self.state.get("blocked"):
            self.state.update(stalls=0,blocked=False,failures={})
        self.state["attempt"]+=1
        self.state.update(in_flight=True,revision=self.revision())
        write(self.backup,self.ev)
        for p in self.reports.glob(self.date+"*.md"):
            write(self.folder/"checkpoint"/str(self.state["attempt"])/p.name,load(p))
        self.save()
        return self.state["attempt"]

    def refresh(self):
        if digest(self.plan)!=self.binding or digest(self.lane.history)!=self.manifest["history"]:
            raise ValueError("Draft input/history changed")
        ev=read(self.evfile)
        check_evidence(ev,self.base)
        check_evidence(ev,read(self.backup))
        normalize_entities(self.history,ev)
        link_comparisons(ev)
        self.issues=inspect_draft(self.folder,self.date,ev,self.history,self.lane.name)
        self.ev=ev
        write(self.evfile,ev)
        self.save_queue()

    def fail(self,exc):
        try:
            self.refresh()
        except (ValueError,OSError,KeyError,TypeError,AttributeError) as invalid:
            if self.evfile.exists():
                shutil.copyfile(self.evfile,self.folder/f"invalid_attempt_{self.state['attempt']}.json")
            self.ev=read(self.backup)
            write(self.evfile,self.ev)
            exc=ValueError(f"{exc}. Restored last good evidence: {invalid}")
        saved=self.folder/"checkpoint"/str(self.state["attempt"])
        old=list(saved.glob(self.date+"*.md"))
        current=list(self.reports.glob(self.date+"*.md"))
        if len(old)==1 and (not current or (len(current)==1 and not current[0].stat().st_size)):
            restored=current[0] if current else self.reports/old[0].name
            shutil.copyfile(old[0],restored)
            shutil.copyfile(old[0],self.reports/"latest.md")
            self.issues=inspect_draft(self.folder,self.date,self.ev,self.history,self.lane.name)
        err=str(exc)[:1900]
        sid=signature(err,self.issues)
        failures=self.state.setdefault("failures",{})
        failures[sid]=failures.get(sid,0)+1
        revision=self.revision()
        stalled=revision==self.state.get("revision")
        self.state.update(in_flight=False,error=err,revision=revision,
                          stalls=(self.state.get("stalls",0)+1 if stalled else 0))
        self.state["blocked"]=failures[sid]>=MAX_STALLED or self.state["stalls"]>=MAX_STALLED
        self.save_queue()
        self.save()
        return err
