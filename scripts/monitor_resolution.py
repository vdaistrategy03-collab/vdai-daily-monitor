"""Bound repeat work without promoting unavailable material to successful coverage."""
from __future__ import annotations
from collections import defaultdict
import copy
import re

from urllib.parse import urlsplit
from monitor_store import read, write, task_key,canonical,SCREEN

MAX_ASSIGNMENTS=2
BLOCKED={401,403,404,410,412,429,451}


def restricted(s):
    return (s.get("http_status") in BLOCKED or
            re.search(r"HTTP_(401|403|404|410|412|429|451)\b|challenge page|captcha|access denied",
                      s.get("error",""),re.I) is not None)


def attempts(db,stamp,lane):
    return dict(db.execute("SELECT key,n FROM attempts WHERE stamp=? AND lane=?",(stamp,lane)))


def proof_index(folder,ev,queries):
    """Only exact search tool inputs can establish an attempted alternative."""
    alternates=defaultdict(dict)
    empty={}
    finished=set()
    def visit(doc):
        for f in doc.get("fallbacks",[]):
            if not isinstance(f,dict) or not f.get("source_url") or not f.get("result"):
                continue
            for q in [f.get("query_or_url")]+list(f.get("additional_queries") or []):
                if isinstance(q,str) and q in queries:
                    alternates[f["source_url"]][q]=str(f["result"])[:320]
                    if f.get('alternate_finished') is True:
                        finished.add(f['source_url'])
        for r in doc.get("coverage",[]):
            if not isinstance(r,dict) or r.get("mode")!="search" or not r.get("result"):
                continue
            q=r.get("query_or_url")
            if isinstance(q,str) and q in queries and r.get("result_urls")==[]:
                empty[(r.get("plan_id"),q)]=str(r["result"])[:320]
    # A later packet may have overwritten a useful prior attempt for the same URL.
    for f in sorted((folder/"work").glob("*/evidence.json")):
        if not (f.parent/"imported").is_file():
            continue
        try:
            decoded=f.parent/'decoded.json'
            visit(read(decoded if decoded.is_file() else f))
            # Transitional packets could store an exact alternate only in their original notes.
            packet=f.parent/'batch.json'
            notes=f.parent/'notes.txt'
            if packet.exists() and notes.exists():
                from monitor_store import load
                rows=read(packet)['rows']
                for line in load(notes).splitlines():
                    parts=[part.strip() for part in line.split('|')]
                    if len(parts) not in (5,6) or parts[1] not in ('B','G') or parts[2] not in queries or not parts[-1]:
                        continue
                    row=rows.get(parts[0])
                    if row and row[0] in ('F','S'):
                        alternates[row[2]][parts[2]]=parts[-1][:320]
                        finished.add(row[2])
        except (ValueError,AttributeError,TypeError,OSError):
            continue
    visit(ev)
    return alternates,empty,finished


def site_reviews(ev,queries):
    reviews=defaultdict(list)
    for row in ev.get("coverage",[]):
        q=row.get('query_or_url','')
        match=re.match(r'^site:([\w.-]+)\s',q)
        if (not match or q not in queries or row.get("mode")!='search' or not row.get("result") or
                not row.get("result_urls") or row.get('status') not in ('success','no_update','fallback_success')):
            continue
        span=row.get("search_window","").split('~')
        if len(span)==2:
            reviews[match[1].lower().removeprefix("www.")].append((span,q,row["result"]))
    return reviews


def reviewed_urls(ev,check,snapshots,queries):
    confirmed=set()
    for row in ev.get('coverage',[]):
        if row.get('mode')!='source' or row.get('plan_id')!=check['id'] or not row.get("result_urls"):
            continue
        for r in row.get("source_reviews",[]):
            url=r.get("url")
            s=snapshots.get(url)
            if not s or not r.get("assessment") or len(r.get("excerpt",""))<20:
                continue
            if "_full_" in check["bucket"] and r.get("full_review") is not True:
                continue
            if s["status"]=='success':
                from monitor_store import load
                if " ".join(r["excerpt"].split()) not in load(s["text_path"]):
                    continue
            elif row.get("status")!="fallback_success" or r.get("fallback_query") not in queries:
                continue
            confirmed.add(url)
    return confirmed


def reconcile(plan,ev,raw,queries,counts,folder):
    """Return actionable tasks, documented gaps and capped tasks still requiring proof."""
    checks={c['id']:c for c in plan['checks']}
    feeds={f['id']:f for f in plan['feeds']}
    snapshots={s['url']:s for s in plan['source_snapshots']}
    active,gaps,blocked=[],[],[]
    sites=site_reviews(ev,queries)
    proof=None
    for task in raw:
        key=task_key(task)
        n=counts.get(key,0)
        mode=task.get('mode') or task['kind']
        if mode=="source":
            c=checks[task['id']]
            denied=[]
            for url in c.get('source_urls',[]):
                snap=snapshots.get(url,{})
                if (snap.get('status')=='failed' and snap.get('http_status') in {401,403,412,429,451}
                        and snap.get('checked_at_utc')):
                    denied.append(dict(url=url,query='',http_status=snap['http_status'],
                        detail=f"HTTP {snap['http_status']}",checked_at_utc=snap['checked_at_utc']))
            if denied or ("_full_" in c["bucket"] and not n):
                remaining=[u for u in c['source_urls'] if u not in {r['url'] for r in denied}]
                remaining=[u for u in remaining if u not in reviewed_urls(ev,c,snapshots,queries)]
                if denied and not remaining:
                    gaps.append(dict(id=task['id'],kind=mode,bucket=task['bucket'],window=task['window'],
                        name=c['subject'],reason="access_restricted",attempts=1,proof=denied))
                    continue
                if remaining:
                    task=dict(task,source_urls=remaining)
        else:
            denied=[]
        if mode=="feed_fallback":
            feed=feeds[task['id']]
            host=(urlsplit(feed['url']).hostname or '').removeprefix('www.').removeprefix('feeds.')
            window=task["window"].split('~')
            match=next(((q,r) for span,q,r in sites.get(host,[]) if span[0]<=window[0] and span[1]>=window[1]),None)
            if match:
                # The site search already ran, but never claim that it reconstructed the feed.
                gaps.append(dict(id=task['id'],kind=mode,bucket=task['bucket'],window=task['window'],
                    name=feed['name'],reason='incomplete_range',attempts=n,shared_alternate=True,
                    proof=[dict(url=feed['url'],query=match[0],detail=match[1][:320])]))
                continue
        if mode not in ('source','feed_fallback','search') or not n:
            (blocked if n>=MAX_ASSIGNMENTS else active).append(task)
            continue
        if proof is None:
            proof=proof_index(folder,ev,queries)
        alternates,empty,finished=proof
        kind=mode
        reason=''
        evidence=[]
        check=checks.get(task['id'],{})
        name=check.get('subject',task['id'])
        if kind=='search':
            required=check.get('required_queries',[])
            rows=[r for r in ev['coverage'] if r.get('plan_id')==task['id'] and r.get('mode')=='search']
            backed={r['query_or_url'] for r in rows if r.get('query_or_url') in queries and r.get('result_urls')}
            missing=[q for q in required if q not in backed]
            # An executed search with no inspectable URL is a limitation, never a news source.
            if missing and all((task['id'],q) in empty for q in missing):
                reason='no_inspectable_result'
                evidence=[dict(query=q,detail=empty[(task['id'],q)],url='') for q in missing]
            elif missing:
                # A search that already returned no inspectable page is still an executed search.
                task=dict(task,required_queries=[q for q in missing if (task['id'],q) not in empty])
        else:
            if kind=='source':
                confirmed=reviewed_urls(ev,check,snapshots,queries)
                urls=[u for u in task.get('source_urls',check.get('source_urls',[])) if u not in confirmed]
                if urls:
                    task=dict(task,source_urls=urls)
                originals=[snapshots.get(url,{}) for url in urls]
            else:
                feed=feeds[task['id']]
                name=feed['name']
                urls=[feed['url']]
                originals=[feed]
            # Close each URL independently. A second URL under the same plan ID can still
            # need work even after the first one has exhausted its official alternative.
            remaining=[]
            hard=False
            for url,snapshot in zip(urls,originals):
                done=(restricted(snapshot) or n>=MAX_ASSIGNMENTS or url in finished or snapshot.get('status')=='failed')
                if done and snapshot.get('status') not in (None,'not_run') and alternates.get(url):
                    q=next(reversed(alternates[url]))
                    evidence.append(dict(url=url,query=q,detail=alternates[url][q]))
                    hard=hard or restricted(snapshot)
                else:
                    remaining.append(url)
            if urls and not remaining:
                reason=('access_restricted' if hard else
                        'incomplete_range' if kind=='feed_fallback' else 'unverified_source')
            elif kind=='source' and remaining:
                task=dict(task,source_urls=remaining)
            if not reason:
                task=dict(task,avoid_queries=[q for url in urls for q in alternates.get(url,{})][-4:])
        if reason:
            gaps.append(dict(id=task['id'],kind=kind,bucket=task['bucket'],window=task['window'],
                             name=name,reason=reason,attempts=n,proof=evidence+denied))
        else:
            (blocked if n>=MAX_ASSIGNMENTS else active).append(task)
    return active,gaps,blocked


def gap_handoff(original,prior,gaps):
    old={e.split('|')[0]:e for e in prior.split(';') if e and e!='none'}
    entries={e.split('|')[0]:e for e in original.split(';') if e and e!='none'}
    for gap in gaps:
        for proof in gap['proof']:
            url=proof['url']
            if not url:
                continue
            start=gap['window'].split('~')[0]
            for source in (old,entries):
                if url in source:
                    start=min(start,source[url].split('|')[-1])
            entries[url]=url+'|NOT_RUN|'+start
    return ';'.join(entries.values()) or 'none'


def project_gaps(p,e,gaps,queries):
    """Never mutate pinned inputs, raw attempts or RSS entries."""
    p['terminal_gaps']=copy.deepcopy(gaps)
    e['terminal_gaps']=copy.deepcopy(gaps)
    sources={g['id']:{r['url'] for r in g['proof']} for g in gaps if g['kind']=='source'}
    feeds={g['id'] for g in gaps if g['kind']=='feed_fallback'}
    searches={g['id'] for g in gaps if g['kind']=='search'}
    def keep(row):
        if row.get('mode')=='source' and row.get('plan_id') in sources:
            row['source_reviews']=[r for r in row.get('source_reviews',[]) if r['url'] not in sources[row['plan_id']]]
            return bool(row['source_reviews'])
        if row.get('feed_id') in feeds:
            return False
        if row.get('mode')=='search' and row.get('plan_id') in searches and row.get('query_or_url') not in queries:
            return False
        return True
    e['coverage']=[r for r in e['coverage'] if keep(r)]
    for row in e['coverage']:
        # .NET treats unquoted K in KST as the UTC offset. Preserve the original for audit.
        stamp=row.get("checked_at_kst","")
        if re.fullmatch(r"\d{4}-\d\d-\d\d \d\d:\d\d \+09:00ST",stamp):
            row["original_checked_at"]=stamp
            row["checked_at_kst"]=stamp[:16]+" KST"
    for event in e['followups']:
        when=event.get("due_kst","")
        if re.fullmatch(r"\d{4}-\d\d-\d\d(?:\s*\([^)]*\))?",when):
            # This is the earliest reminder, not a claim about a local publication time.
            event["original_due"]=when
            event["due_kst"]=when[:10]+" 00:00 KST"
            event["reason"]+=f" (원자료 {when}, 시각 미확정으로 해당 날짜 KST 시작부터 재확인)"
    for item in e["discovery_candidates"]:
        if (item.get('verification')=='corroborated' and item.get('decision')=='include' and
                len({urlsplit(u).netloc.lower().removeprefix('www.') for u in item.get('verification_urls',[])})<2):
            item.update(decision='unverified',verification='unverified',reason_code='pending_verification',
                        reason='독립 출처가 두 곳 미만이므로 확인 보류. '+item['reason'])
        for key in ("event_date","published_at"):
            if key in item and not item[key]:
                item[key]="시각 미확인"
        if not item.get("basis_urls") and item.get("verification_urls"):
            item["basis_urls"]=list(item["verification_urls"])
    normalize_feed_records(p,e)


def normalize_feed_records(plan,ev):
    """Surface RSS-only leads explicitly; no article verification is inferred from a feed."""
    entries={i["id"]:(i,f['url']) for f in plan['feeds'] for i in f['entries']}
    ledger={canonical(c['url']):c for c in ev['discovery_candidates']}
    for g in ev["feed_triage"]:
        urls=g.get("candidate_urls")
        if isinstance(urls,str):
            g["candidate_urls"]=[urls] if urls else []
        elif urls=={}:
            g["candidate_urls"]=[]
        for key in g["entry_ids"]:
            if key not in entries:
                continue
            entry,feed=entries[key]
            if not entry.get('url'):
                continue
            url=canonical(entry['url'])
            c=ledger.get(url)
            if c and not c.get("basis_urls") and c["decision"]=="unverified":
                c.update(basis_urls=[feed],basis_kind="rss_metadata")
            if c or (g['decision']!='candidate' and
                     not (g['decision']=='out_of_scope' and SCREEN.search(entry['title']))):
                continue
            candidate=dict(url=entry['url'],title=entry['title'],decision='unverified',event_date='미확인',
                published_at=str(entry.get('published') or '미확인'),verification='unverified',verification_urls=[],
                reason_code='pending_verification',tv_path=g['reason'],basis_urls=[feed],basis_kind='rss_metadata',
                reason='피드 제목·요약 판정만 확인. 기사 원문 검증 보류. '+g['reason'])
            ledger[url]=candidate
            ev['discovery_candidates'].append(candidate)
            if g['decision']=='candidate' and entry['url'] not in g['candidate_urls']:
                g['candidate_urls'].append(entry['url'])


def gap_notes(gaps):
    reasons=dict(access_restricted='접근 제한',incomplete_range='RSS 기간 일부 미확인',
                 unverified_source='원문 확인 미완료',no_inspectable_result='지정 검색에서 원문 URL 미확인')
    groups=defaultdict(set)
    for gap in gaps:
        groups[gap['reason']].add(gap['name'].strip().replace('\n',' '))
    return ['- '+reasons[k]+' — '+', '.join(sorted(names)) for k,names in groups.items()]


def disclose(report,latest,gaps):
    if not gaps:
        return
    from monitor_store import load
    original=load(report)
    if original!=load(latest):
        raise ValueError("Report and latest.md differ before disclosure")
    if '## 불확실성 및 검증 공백' not in original:
        raise ValueError("Missing verification gaps section")
    header,tail=original.rsplit('## 불확실성 및 검증 공백',1)
    notes=gap_notes(gaps)
    body=[line for line in tail.strip().splitlines() if line.strip() not in ('해당 없음','- 해당 없음',*notes)]
    text=header+'## 불확실성 및 검증 공백\n\n'+'\n'.join(body+notes)+'\n'
    for f in (report,latest):
        write(f,text)
