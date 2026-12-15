"""Isolated controller + production validator regressions. No remote writes or model calls."""
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import json
import datetime as dt
import subprocess
import os
import shutil
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0,str(Path(__file__).parent))
import monitor_day as md
import monitor_store as ms
import monitor_resolution as mr
import monitor_compact as mc
import monitor_draft as dra
import monitor_editor as ed
import measure_monitor_research as measure

END="2026-12-14 07:00 KST"
PRIOR="2026-12-05 07:00 KST"
STAMP="2026-12-14_07-00-03"
WINDOW=PRIOR+"~"+END
SNAP="\n".join(k+"=none" for k in md.SNAPSHOTS)
PREV="\n".join("bucket."+k+"=NOT_DUE;attempt_window=none;last_completed_end_kst="+PRIOR for k in md.BUCKETS)+"\n"+SNAP


def report(lane):
    sections={key:"해당 없음" for key in md.SECTIONS}
    if lane=="tv":
        sections["AI 규제 동향"]=md.PENDING
    else:
        sections[md.SECTIONS[-1]]="- AI 규제 Tier 2 주간 7일 점검, 시험용 원문 미완료"
    return ("# 일간 TV 모니터링 리포트\n\n- 실행일: 2026-12-14\n- 실행 시각: "+END+
        "\n- 실행 방식: 자동(Codex)\n- 기준 시각: "+END+"\n- 검색 구간: "+PRIOR+" ~ "+END+"\n\n"+
        "\n\n".join("## "+name+"\n\n"+body for name,body in sections.items())+"\n")


class Workflow(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.root=Path(self.temp.name)
        self.db=ms.connect(self.root/"test.db")

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_research_target_includes_30_minutes_and_requires_completion(self):
        self.assertEqual(measure.RESEARCH_TARGET_SECONDS,1800)
        self.assertTrue(measure.within_research_target(True,25*60+15))
        self.assertTrue(measure.within_research_target(True,1800))
        self.assertFalse(measure.within_research_target(True,1800.0001))
        self.assertFalse(measure.within_research_target(False,1500))

    def test_daily_research_time_stops_before_draft_retries(self):
        day=self.root/"days"/"2026-12-14"
        ms.write(day/"day.json",dict(stamp="2026-12-14_07-00-00"))
        for lane,first in (("tv","07:30:00"),("regulation","07:30:01")):
            f=day/lane
            events=[dict(state="composing",deferred=0,at="2026-12-14T"+t+"+09:00")
                    for t in (first,"08:45:00")]
            ms.write(f/"activity.jsonl","".join(json.dumps(e)+"\n" for e in events))
            ms.write(f/"status.json",events[-1])
        result=subprocess.run(md.PS+[str(ms.SCRIPTS/"get_report_status.ps1"),"-LogDir",str(self.root),
             "-ReportDate","2026-12-14","-Json"],capture_output=True)
        self.assertEqual(result.returncode,1)  # The draft is still unpublished.
        status=json.loads(result.stdout.decode("utf-8-sig",errors="replace"))
        self.assertEqual(status["research_target_minutes"],30)
        self.assertEqual(status["tv"]["research_timing"]["elapsed_seconds"],1800)
        self.assertTrue(status["tv"]["research_timing"]["within_target"])
        self.assertFalse(status["regulation"]["research_timing"]["within_target"])

    def test_deadlines(self):
        t=dt.datetime(2026,12,14,8,39,tzinfo=ms.KST)
        for mins,state in ((0,"research"),(1,"compose"),(13,"publish"),(21,"closed")):
            self.assertEqual(md.phase_at(t+dt.timedelta(minutes=mins)),state)

    def test_empty_tv_calendar_needs_both_published_fields_and_actual_comparison(self):
        row=dict(plan_id="event_activation",mode="state",bucket="event_active_search",status="success",
                 result_urls=[],query_or_url="history.previous_handoff",
                 result="Compared event_calendar=none and active_event_windows=none.")
        def projected(prior=PREV,lane="tv",**changes):
            plan=dict(lane=lane,checks=[])
            ev=dict(coverage=[dict(row,**changes)])
            _,view=md.project_review(plan,ev,[],prior)
            self.assertEqual(ev["coverage"][0],dict(row,**changes))
            return view["coverage"][0]
        self.assertEqual(projected(PREV.replace("\n","\r\n")),dict(row,status="no_update",original_status="success"))
        for prior in ("", "event_calendar=none", PREV.replace("event_calendar=none","event_calendar=expo"),
                      PREV.replace("active_event_windows=none","active_event_windows=live"),
                      "event_calendar=expo\n"+PREV):
            self.assertEqual(projected(prior),row)
        self.assertEqual(projected(lane="regulation"),row)
        for change in (dict(result_urls=["https://example.test/calendar"]),dict(mode="search"),
                       dict(query_or_url="web"),dict(result="Unable to check"),dict(status="failed"),
                       dict(plan_id="other"),dict(bucket="event_calendar_monthly")):
            self.assertEqual(projected(**change),dict(row,**change))

    def test_restricted_once_with_real_alternative_and_bounded_retries(self):
        url="https://example.test/auth"
        check=dict(id="official",bucket="priority_official",source_urls=[url],modes=["source"],window=WINDOW)
        task=dict(id="official",bucket=check["bucket"],kind="check",mode="source",window=WINDOW)
        s=dict(url=url,status="failed",http_status=403,error="HTTP_403",title="")
        plan=dict(source_snapshots=[s],checks=[check],feeds=[],run_end_kst=END)
        ev={k:[] for k in ms.ARRAYS}
        ms.write(self.root/"notes.txt","1|G|site:example.test updated|-|403, alternate did not expose an article")
        mc.decode(plan,[task],ev,self.root/"notes.txt")
        counts={ms.task_key(task):1}
        active,gaps,blocked=mr.reconcile(plan,ev,[task],set(),counts,self.root)
        self.assertEqual((len(active),len(gaps),len(blocked)),(1,0,0))
        active,gaps,blocked=mr.reconcile(plan,ev,[task],{'site:example.test updated'},counts,self.root)
        self.assertEqual((len(active),len(gaps),len(blocked)),(0,1,0))
        self.assertEqual(gaps[0]["reason"],"access_restricted")
        self.assertIn("|NOT_RUN|"+PRIOR,mr.gap_handoff("none","none",gaps))
        counts[ms.task_key(task)]=2
        active,gaps,blocked=mr.reconcile(plan,ev,[task],set(),counts,self.root)
        self.assertEqual((len(active),len(gaps),len(blocked)),(0,0,1))
        s.update(status="success",http_status=200,error="")
        del ev["fallbacks"][0]['alternate_finished']
        active,gaps,blocked=mr.reconcile(plan,ev,[task],{'site:example.test updated'},counts,self.root)
        self.assertEqual(gaps[0]["reason"],"unverified_source")

    def test_two_urls_only_retry_the_missing_document(self):
        one,two="https://docs.test/a","https://docs.test/b"
        task=dict(kind="check",mode="source",id="docs",bucket="ai_p1_full_weekly",window=WINDOW,source_urls=[one,two])
        plan=dict(checks=[task],feeds=[],source_snapshots=[dict(url=u,status="success") for u in [one,two]])
        q="site:docs.test A"
        ev=dict(coverage=[],fallbacks=[dict(source_url=one,query_or_url=q,result="Full text unavailable",alternate_finished=True)])
        counts={ms.task_key(task):1}
        active,gaps,blocked=mr.reconcile(plan,ev,[task],{q},counts,self.root)
        self.assertFalse(gaps or blocked)
        self.assertEqual(active[0]['source_urls'],[two])
        self.assertEqual(task['source_urls'],[one,two])
        ev["fallbacks"].append(dict(source_url=two,query_or_url="site:docs.test B",result="Index only",alternate_finished=True))
        active,gaps,blocked=mr.reconcile(plan,ev,[task],{q,"site:docs.test B"},counts,self.root)
        self.assertFalse(active or blocked)
        self.assertCountEqual([row['url'] for row in gaps[0]['proof']],[one,two])

    def test_denied_url_does_not_hide_another_url_or_a_required_query(self):
        folder,args=self.fixture("tv")
        plan=ms.read(args["input"])
        ev=ms.read(args["evidence"])
        c=plan["checks"][0]
        denied,second="https://example.test/private","https://example.test/public"
        c.update(modes=["source","search"],source_urls=[denied,second])
        snap=dict(url=denied,status="failed",checked_at_utc="2026-12-14T01:00:00Z",http_status=403,raw_path="")
        plan["source_snapshots"]=[snap]
        task=dict(id=c["id"],kind="check",mode="source",bucket=c["bucket"],window=WINDOW)
        search=dict(task,mode="search")
        active,gaps,blocked=mr.reconcile(plan,ev,[task,search],set(),{},self.root)
        self.assertFalse(gaps or blocked)
        self.assertEqual(active[0]["source_urls"],[second])
        self.assertEqual(active[1],search)
        c["source_urls"]=[denied]
        active,gaps,blocked=mr.reconcile(plan,ev,[task],set(),{},self.root)
        self.assertFalse(active or blocked)
        self.assertEqual(gaps[0]["proof"][0]["http_status"],403)
        mr.project_gaps(plan,ev,gaps,{c["id"]})
        def verify():
            ms.write(args["input"],plan)
            ev["discovery_input_sha256"]=ms.digest(args["input"])
            ms.write(args["evidence"],ev)
            md.invoke("validate_discovery_evidence.ps1",["-InputPath",args["input"],"-EvidencePath",args["evidence"],
                      "-HistoryPath",args["history"],"-TracePath",args["trace"],"-Scope","tv","-ResearchOnly"])
        verify()
        plan["terminal_gaps"][0]["proof"][0]["http_status"]=429
        with self.assertRaisesRegex(RuntimeError,"Unproven access denial"):
            verify()

    def test_excerpt_uses_exact_text_without_altering_numbers(self):
        original="Example (JTC 21) is preparing a draft in 2026 ."
        ms.write(self.root/"article.txt",original)
        snap=dict(status="success",text_path=str(self.root/"article.txt"))
        proposed="JTC 21 is preparing a draft in 2026."
        record=dict(excerpt=proposed)
        mc.align_excerpt(snap,record)
        self.assertEqual(record["submitted_excerpt"],proposed)
        self.assertEqual(record["excerpt"],"JTC 21) is preparing a draft in 2026 .")
        record=dict(excerpt=proposed.replace("2026","2027"))
        mc.align_excerpt(snap,record)
        self.assertNotIn("submitted_excerpt",record)
        ms.write(self.root/"article.txt",original+" "+original)
        record=dict(excerpt=proposed)
        mc.align_excerpt(snap,record)
        self.assertNotIn("submitted_excerpt",record)

    def test_article_number_only_from_unique_full_original(self):
        text="第六十四条 本条例自2025年1月1日起施行。"
        excerpt=text.split(" ")[1]
        snap=dict(status="success",text_path=str(self.root/"law.txt"))
        for original,full,expected in [(text,True,text),(text,False,excerpt),(text+text,True,excerpt),
                                       ("another source "+excerpt,True,excerpt)]:
            ms.write(self.root/"law.txt",original)
            review=dict(excerpt=excerpt,full_review=full)
            mc.align_excerpt(snap,review)
            self.assertEqual(review["excerpt"],expected)

    def test_compact_queries_and_empty_result(self):
        queries=['first','Korean TV']
        task=dict(kind="check",mode="search",id="abc",bucket="priority_official",window=WINDOW,required_queries=queries)
        plan=dict(checks=[task],feeds=[],source_snapshots=[],run_end_kst=END)
        ev={k:[] for k in ms.ARRAYS}
        notes=self.root/"notes.txt"
        ms.write(notes,"1|https://example.test/1|Inspected\n2|-|No accessible articles\nC|https://example.test/1|Test|-|Status unknown|unverified")
        mc.decode(plan,[task],ev,notes)
        self.assertEqual(len(ev['coverage']),2)
        self.assertEqual(ev['discovery_candidates'][0]['decision'],'unverified')
        counts={ms.task_key(task):1}
        active,gaps,blocked=mr.reconcile(plan,ev,[task],{'first'},counts,self.root)
        self.assertEqual(active[0]['required_queries'],['Korean TV'])
        active,gaps,blocked=mr.reconcile(plan,ev,[task],set(queries),counts,self.root)
        self.assertEqual(gaps[0]['reason'],'no_inspectable_result')
        self.assertEqual(gaps[0]['proof'][0]['query'],'Korean TV')
        queries.append('additional required search')
        active,gaps,blocked=mr.reconcile(plan,ev,[task],set(queries[:2]),counts,self.root)
        self.assertEqual(active[0]['required_queries'],['additional required search'])
        self.assertFalse(gaps or blocked)

    def test_only_reuse_site_search_for_matching_feed_and_full_window(self):
        task=dict(kind="feed_fallback",id="feed",bucket="failed_fallbacks",window=WINDOW)
        feed=dict(id="feed",name="News",url="https://feeds.example.test/news",retention_gap=True)
        plan=dict(checks=[],feeds=[feed],source_snapshots=[])
        query="site:example.test TV announcement"
        row=dict(mode="search",query_or_url=query,search_window=WINDOW,status='success',
                 result_urls=['https://example.test/news'],result="Checked regional launch")
        ev=dict(coverage=[row])
        def evaluate():
            return mr.reconcile(plan,ev,[task],{query},{},self.root)
        active,gaps,blocked=evaluate()
        self.assertFalse(active or blocked)
        self.assertTrue(gaps[0]['shared_alternate'])
        row['search_window']=END+'~'+END
        self.assertEqual(evaluate()[0],[task])
        row['search_window']=WINDOW
        feed["url"]="https://unrelated.test/feed"
        self.assertEqual(evaluate()[0],[task])
        feed["url"]="https://example.test/feed"
        self.assertEqual(mr.reconcile(plan,ev,[task],set(),{},self.root)[0],[task])

    def test_returned_state_requires_published_origin(self):
        plan=dict(checks=[],feeds=[],source_snapshots=[],run_end_kst=END,followups=[],pending_candidates=[])
        row=dict(id='new',lane='tv',url='https://test.org/ai',status='pending',due_kst=END)
        ev={key:[] for key in ms.ARRAYS}
        ev['followups']=[row]
        ms.persist(self.db,plan,ev,[],'tv','test')
        ms.prepare_changes(self.db,plan,'tv')
        self.assertEqual(plan['followups'],[])
        ms.persist(self.db,plan,ev,[],'tv','proof',published=True)
        ms.prepare_changes(self.db,plan,'tv')
        self.assertEqual(plan['followups'][0]['published_origin'],'proof')

    def test_only_unchanged_articles_from_checked_run_are_reused(self):
        entry=dict(id='abc',title='TV launch',url='https://tv.test/1',summary='New price',published='2026-12-13')
        plan=dict(checks=[],feeds=[dict(id='1',entries=[entry])],pending_candidates=[],run_end_kst=END,published_commit='A')
        ev={key:[] for key in ms.ARRAYS}
        ev['feed_triage']=[dict(entry_ids=['abc'],candidate_urls=[entry['url']],decision='candidate',reason='price')]
        ev['discovery_candidates']=[dict(url=entry['url'],title=entry['title'],decision='unverified')]
        a,b=self.root/'input.json',self.root/'evidence.json'
        ms.write(a,plan)
        ms.write(b,ev)
        self.db.execute('INSERT INTO reviewed_today VALUES(?,?,?,?,?,?)',('tv',END,'A',str(self.root),ms.digest(a),ms.digest(b)))
        new={key:[] for key in ms.ARRAYS}
        self.assertEqual(ms.reuse_checked_articles(self.db,plan,new,'tv'),1)
        self.assertEqual(new['discovery_candidates'][0]['decision'],'unverified')
        new={key:[] for key in ms.ARRAYS}
        entry['summary']='Price revised'
        self.assertEqual(ms.reuse_checked_articles(self.db,plan,new,'tv'),0)
        entry['summary']='New price'
        plan['run_end_kst']="2026-12-15 07:00 KST"
        self.assertEqual(ms.reuse_checked_articles(self.db,plan,new,'tv'),0)

    def test_gaps_do_not_clear_queries_or_rss(self):
        folder,args=self.fixture("tv")
        plan=ms.read(args['input'])
        ev=ms.read(args['evidence'])
        feed=plan['feeds'][0]
        feed.update(retention_gap=True,name="Test feed")
        limited=plan['checks'][0]
        proof=dict(url=feed['url'],query=limited['id'],detail="Alternate search did not fill the range")
        gap=dict(id=feed['id'],kind='feed_fallback',name=feed['name'],bucket='failed_fallbacks',
                 reason='incomplete_range',attempts=2,window=WINDOW,proof=[proof])
        mr.project_gaps(plan,ev,[gap],{limited['id']})
        report_path=folder/"new_features/2026-12-14.md"
        mr.disclose(report_path,folder/"new_features/latest.md",[gap])
        def save():
            ms.write(args['input'],plan)
            ev['discovery_input_sha256']=ms.digest(args['input'])
            ms.write(args['evidence'],ev)
            ms.write(args['handoff'],md.handoff(plan,ev,PREV,SNAP))
        def verify():
            md.invoke("validate_discovery_evidence.ps1",["-InputPath",args['input'],"-EvidencePath",args["evidence"],
                "-HistoryPath",args["history"],"-TracePath",args["trace"],"-Scope","tv"])
        save()
        md.stage(folder,STAMP,"validate",**args)
        self.assertTrue(md.fields(ms.load(args['handoff']))['bucket.failed_fallbacks'].endswith(PRIOR))
        plan["terminal_gaps"][0]['proof'][0]['query']='forged unexecuted query'
        save()
        with self.assertRaisesRegex(RuntimeError,"Untraced gap"):
            verify()
        plan["terminal_gaps"][0]['proof'][0]['query']=limited['id']
        feed['entries']=[dict(id='unreviewed')]
        save()
        with self.assertRaisesRegex(RuntimeError,"Unreviewed collected entry"):
            verify()

    def test_independent_publication(self):
        clock=dt.datetime(2026,12,14,8,25,tzinfo=ms.KST)
        day=md.Day(self.root,clock,"dry")
        ms.write(day.folder/"tv/verified.json",{})
        with patch.object(md,"now",return_value=clock),patch.object(day,"publish") as release:
            day.publish_ready()
            release.assert_called_once_with(False,late=False)
            ms.write(day.folder/"regulation/verified.json",{})
            release.reset_mock()
            day.publish_ready()
            release.assert_called_once_with(True)
            release.reset_mock()
            release.side_effect=[ValueError("Duplicate event across drafts"),None]
            day.publish_ready()
            self.assertEqual([c.args[0] for c in release.call_args_list],[True,False])
        ms.write(day.receipt,dict(kind="tv"))
        with patch.object(md,"now",return_value=clock.replace(hour=9)),patch.object(day,"publish") as release:
            day.publish_ready()
            release.assert_called_once_with(False,late=True)
        ms.write(day.receipt,dict(kind="tv_late"))
        with patch.object(day,"publish") as release:
            day.publish_ready()
            release.assert_not_called()

    def test_verified_retry_has_no_model_dependency(self):
        clock=dt.datetime(2026,12,14,10,tzinfo=ms.KST)
        day=md.Day(self.root,clock,"dry")
        ms.write(day.folder/"model.json",dict(model="prior",effort="prior"))
        ms.write(day.folder/"tv/verified.json",{})
        ms.write(day.root/"quota.json",dict(until=(clock+dt.timedelta(hours=2)).isoformat()))
        def receipt(include_reg,late):
            self.assertFalse(include_reg)
            self.assertTrue(late)
            ms.write(day.receipt,dict(kind="tv_late"))
        with patch.object(md,"now",return_value=clock),patch.object(md,"prepare_day",return_value={}), \
             patch.object(md,"stage") as stage,patch.object(day,"publish",side_effect=receipt) as release:
            self.assertEqual(day.run(),0)
            self.assertEqual(day.run(),0)
            stage.assert_not_called()
            release.assert_called_once()
        day.receipt.unlink()
        with patch.object(md,"now",return_value=clock.replace(hour=7)),patch.object(day,"publish") as release:
            self.assertEqual(day.run(),75)
            release.assert_not_called()

    def test_short_page_anchor_needs_literal_unique_text(self):
        from monitor_originals import passage
        q="令和7年12月19日 本部決定"
        original="人工知能関連技術の研究開発及び活用の適正性確保に関する指針 "+q
        restored=passage(original,q)
        self.assertTrue(len(restored)>=20 and restored in original and q in restored)
        self.assertFalse(passage(original+" "+original,q))
        self.assertFalse(passage(original,q.replace('19','18')))

    def test_full_source_requires_all_pages_and_stable_version(self):
        at=dt.datetime(2026,12,14,7,tzinfo=ms.KST)
        day=md.Day(self.root,at,"dry")
        day.job=dict(stamp=STAMP)
        lane=md.Lane(day,"regulation")
        try:
            path=self.root/"text.txt"
            body="The requirement applies to television platforms. "*300
            ms.write(path,body)
            url="https://example.test/primary"
            snap=dict(url=url,status="success",text_path=str(path),text_sha256=ms.digest(path),title="Act",last_modified="1")
            task=dict(id="a",bucket="ai_p0_full_weekly",source_urls=[url],window=WINDOW,kind="check",mode="source")
            lane.plan=dict(checks=[task],source_snapshots=[snap],feeds=[],run_end_kst=END)
            ms.write(lane.evidence,{k:[] for k in ms.ARRAYS})
            q=md.OriginalQueue(lane,[task])
            tasks=q.next_batch(set())
            self.assertEqual(len(tasks),2)
            self.assertTrue(q.holds(task))
            self.assertFalse(q.next_batch({ms.task_key(t) for t in tasks}))
            ms.write(self.root/"notes.txt","1|R|The requirement applies to television|First part\n2|R|A different and unsupported quote|Invalid")
            q.import_pages(self.root,tasks)
            self.assertFalse(q.apply())
            resumed=md.OriginalQueue(lane,[task])
            self.assertEqual(resumed.reused,1)
            self.assertEqual(resumed.next_batch(set()),[tasks[1]])
            ms.write(self.root/"notes.txt","1|R|The requirement applies to television|Second part")
            resumed.import_pages(self.root,[tasks[1]])
            self.assertTrue(resumed.apply())
            self.assertFalse(resumed.apply())
            self.assertFalse(resumed.holds(task))
            review=ms.read(lane.evidence)['coverage'][0]['source_reviews'][0]
            self.assertTrue(review['full_review'])
            self.assertEqual(review['page_reviews'][-1]['end'],len(body))
            snap["last_modified"]="2"
            changed=md.OriginalQueue(lane,[task])
            self.assertEqual(changed.reused,0)
            ms.write(self.root/"notes.txt","1|L|The requirement applies to television|Missing original\n2|R|The requirement applies to television|Part 2")
            changed.import_pages(self.root,changed.next_batch(set()))
            self.assertFalse(changed.holds(task))
            self.assertFalse(changed.apply())
        finally:
            lane.db.close()

    def test_validator_rejects_incomplete_or_cross_page_quotes(self):
        folder,args=self.fixture("regulation")
        plan=ms.read(args['input'])
        ev=ms.read(args['evidence'])
        path=folder/"primary.txt"
        p1="2026 first rule for platforms. \U0001f4fa\r\n"
        p2="A second rule for audio descriptions."
        ms.write(path,p1+p2)
        url="https://example.test/source"
        snap=dict(url=url,status="success",text_path=str(path),text_sha256=ms.digest(path),raw_path="")
        plan['source_snapshots'].append(snap)
        check=dict(id='reviewed_full',bucket="ai_p0_full_weekly",window=WINDOW,modes=["source"],source_urls=[url])
        plan["checks"].append(check)
        pages=[dict(kind='R',excerpt=t[:24],assessment="Verified",utf16_length=len(t.replace("\r\n","\n").encode("utf-16-le"))//2) for t in [p1,p2]]
        rev=dict(url=url,excerpt=p1[:24],assessment="Verified",full_review=True,page_reviews=pages,text_sha256=snap['text_sha256'])
        ev["coverage"].append(dict(plan_id=check['id'],check_id=check['id'],bucket=check["bucket"],mode="source",window=WINDOW,
                 search_window=WINDOW,checked_at_kst=END,status="success",result="Checked",query_or_url=url,
                 result_urls=[url],source_reviews=[rev]))
        ms.write(args["input"],plan)
        ev["discovery_input_sha256"]=ms.digest(args["input"])
        def verify():
            ms.write(args["evidence"],ev)
            md.invoke("validate_discovery_evidence.ps1",["-InputPath",args["input"],"-EvidencePath",args["evidence"],
                      "-HistoryPath",args["history"],"-TracePath",args["trace"],"-Scope","regulation","-ResearchOnly"])
        verify()
        pages.pop()
        with self.assertRaisesRegex(RuntimeError,"Incomplete page range"):
            verify()
        pages[0]["excerpt"]=p2[:25]
        with self.assertRaisesRegex(RuntimeError,"Page excerpt absent from range"):
            verify()

    def test_parallel_queue(self):
        clock=dt.datetime(2026,12,14,7,tzinfo=ms.KST)
        day=md.Day(self.root,clock,"dry")
        day.job=dict(stamp=STAMP)
        lane=md.Lane(day,"tv")
        try:
            lane.plan=dict(checks=[],feeds=[],source_snapshots=[],run_end_kst=END)
            data=[dict(kind="entry",id=str(i),bucket="priority_rss_media",reason="RSS entry not reviewed") for i in range(117)]
            ms.write(lane.evidence,{k:[] for k in md.ARRAYS})
            done=[]
            def finish(folder,tasks,idx):
                done.extend(t["id"] for t in tasks)
            def remain():
                return [t for t in data if t["id"] not in done]
            with patch.object(lane,"remaining",return_value=300),patch.object(lane,"progress",side_effect=remain), \
                 patch.object(lane,"task_pass",return_value=0),patch.object(lane,"import_part",side_effect=finish):
                self.assertFalse(lane.research(data))
            self.assertCountEqual(done,[t["id"] for t in data])
        finally:
            lane.db.close()

    def test_review_workflow_reaches_production_validator_without_reopening_same_text(self):
        folder,args=self.fixture("regulation")
        day=md.Day(self.root,dt.datetime(2026,12,14,7,tzinfo=ms.KST),"dry")
        day.job=dict(stamp=STAMP,run_end=END,tip="a"*40)
        lane=md.Lane(day,"regulation")
        try:
            text=self.root/"reviewable.txt"
            body="Consumer privacy legislation applies to connected TV services. "*300
            ms.write(text,body)
            plan=ms.read(args["input"])
            url="https://agency.test/act"
            plan["source_snapshots"].append(dict(url=url,title="Act",raw_path="",text_path=str(text),
                status="success",text_sha256=ms.digest(text),sha256=ms.digest(text)))
            plan["checks"].append(dict(id="official_text",subject="Statute",bucket="ai_p0_full_weekly",modes=["source"],
                                       source_urls=[url],window=WINDOW,required_queries=[]))
            lane.plan=plan
            for src,dest in [(args["trace"],lane.trace),(args["history"],lane.history),(args["evidence"],lane.evidence)]:
                shutil.copyfile(src,dest)
            ms.write(lane.planfile,plan)
            def read_pages(packet,work,rows,number,seconds):
                ms.write(work/"notes.txt","\n".join(str(i+1)+"|R|Consumer privacy legislation applies|Act section "+str(i) for i in range(len(rows))))
                return 0
            with patch.object(lane,"remaining",return_value=300),patch.object(md.OriginalQueue,"run",read_pages), \
                 patch.object(lane,"task_pass",side_effect=AssertionError("No alternate needed")):
                self.assertFalse(lane.research(lane.progress()))
                checked=lane.audit_research([])
                self.assertEqual(checked["pages"]["remaining"],0)
                self.assertEqual(checked["pages"]["reviewed"],2)
                self.assertFalse(lane.progress())
        finally:
            lane.db.close()

    def test_weekly_review_can_use_idle_slot_while_sweep_is_in_flight(self):
        day=md.Day(self.root,dt.datetime(2026,12,14,7,tzinfo=ms.KST),"dry")
        day.job=dict(stamp=STAMP)
        lane=md.Lane(day,"regulation")
        try:
            data=[dict(id=k,kind="check",mode=k,modes=[k],window=WINDOW,bucket=b,reason="missing evidence")
                for k,b in (("search","ai_tier1_t1_t5"),("source","ai_p0_full_weekly"))]
            lane.plan=dict(checks=data,feeds=[],source_snapshots=[],run_end_kst=END)
            ms.write(lane.evidence,{k:[] for k in md.ARRAYS})
            concurrent=threading.Event()
            started,done=[],[]
            def perform(folder,tasks,number,seconds):
                if tasks[0]["mode"]=="source":
                    concurrent.set()
                else:
                    started.append(concurrent.wait(4))
                return 0
            def finish(folder,tasks,idx):
                done.extend(t["id"] for t in tasks)
            def remain():
                return [t for t in data if t["id"] not in done]
            with patch.object(lane,"remaining",return_value=300),patch.object(lane,"progress",side_effect=remain), \
                 patch.object(lane,"task_pass",side_effect=perform),patch.object(lane,"import_part",side_effect=finish):
                self.assertFalse(lane.research(data))
            self.assertEqual(started,[True])
            self.assertCountEqual(done,["source","search"])
        finally:
            lane.db.close()

    def make_repo(self):
        repo=self.root/"site"
        repo.mkdir()
        def git(*args):
            return subprocess.check_output(["git","-C",str(repo),"-c","user.name=QA","-c","user.email=qa@example.test",
                "-c","core.autocrlf=false",*args],timeout=30).decode("utf-8").strip()
        git("init","-q","-b","main")
        page=repo/"new_features/2025-01-01_과거.md"
        ms.write(page,"## 기타 항목\n\n1. **삼성전자 TV**\n\n- [News](https://example.test/Review?utm_source=abc)\n")
        git("add",".")
        git("commit","-qm","QA seed")
        return repo,page,git

    def test_published_index_updates(self):
        repo,page,git=self.make_repo()
        self.assertEqual(ms.index_history(self.db,"HEAD",repo),1)
        self.assertEqual(ms.index_history(self.db,"HEAD",repo),0)
        for name in ("삼성전자","삼성","https://EXAMPLE.test/Review","news"):
            self.assertEqual(len(ms.lookup(self.db,name)["records"]),1)
        self.assertFalse(md.indexed_history(self.db,"HEAD",ms.now())["items"])
        old=md.history_for_validation(self.db,dict(published_commit="HEAD",items=[]),{"items":[]},
            "[Same article](https://example.test/Review?utm_source=x)")
        self.assertEqual(old["items"][0]["title"],"삼성전자 TV")
        with self.assertRaises(ValueError):
            md.history_for_validation(self.db,dict(published_commit="other",items=[]),{"items":[]},"")
        ms.write(page,"## AI 규제 동향\n\n1. **변경 시행일**\n\n- new\n")
        git("commit","-qam","Replace")
        self.assertEqual(ms.index_history(self.db,"HEAD",repo),1)
        self.assertFalse(ms.lookup(self.db,"삼성전자")["records"])
        self.assertEqual(len(ms.lookup(self.db,"시행일")["records"]),1)

    def test_local_publication_and_stale_guard(self):
        repo,_,git=self.make_repo()
        original=git("rev-parse","HEAD")
        remote=self.root/"local.git"
        git("clone","--bare","-q",".",str(remote))
        scripts=repo/"scripts"
        scripts.mkdir()
        for src in ms.SCRIPTS.glob("*.ps1"):
            shutil.copyfile(src,scripts/src.name)
        folder=self.root/"publish"
        for name in ("2026-12-14.md","latest.md"):
            ms.write(folder/"new_features"/name,report("tv"))
        ack=folder/"pushed.json"
        req=folder/"request.json"
        env=dict(os.environ,REMOTE_URL=remote.as_posix(),BRANCH="main",GITHUB_AUTH_FILE=str(repo/"absent"),
                 GIT_ALLOW_PROTOCOL="file",GIT_TERMINAL_PROMPT="0",CODEX_LOG_DIR=str(folder))
        for var in ("TV_AI_DAILY_GIT_DIR","TV_AI_DAILY_WORK_DIR","GIT_DIR","GIT_WORK_TREE","GIT_INDEX_FILE"):
            env.pop(var,None)
        def push(tip):
            ms.write(req,dict(action="publish",directory=str(folder),stamp=STAMP,tip=tip,dry_run=False,
                output=str(ack),deadline=(ms.now()+dt.timedelta(minutes=3)).isoformat(),
                hash=ms.digest(folder/"new_features/latest.md")))
            return subprocess.run(md.PS+[str(scripts/"monitor_stage.ps1"),"-RequestPath",str(req)],cwd=repo,
                env=env,capture_output=True,timeout=60)
        rejected=push("a"*40)
        self.assertNotEqual(rejected.returncode,0)
        self.assertIn(b"Refusing stale publication",rejected.stderr)
        self.assertFalse(ack.exists())
        accepted=push(original)
        self.assertEqual(accepted.returncode,0,accepted.stderr.decode("utf-8","replace"))
        self.assertEqual(ms.read(ack)["tip"],git("--git-dir="+str(remote),"rev-parse","main"))
        self.assertEqual(git("--git-dir="+str(remote),"show","main:new_features/latest.md"),report("tv").strip())
        self.assertEqual(ms.load(repo/"new_features/latest.md"),report("tv"))
        self.assertIn("] Publish completed.",ms.load(folder/"control.log"))

    def test_retry_and_merge(self):
        tasks=[dict(kind="entry",id=str(i),bucket="priority_rss_media") for i in range(35)]
        job=dict(stamp=STAMP)
        plan=dict(checks=[])
        first=md.select_tasks(self.db,job,"tv",tasks,plan)
        with self.db:
            self.db.executemany("INSERT INTO attempts VALUES(?,?,?,1,'timeout',1)",[(STAMP,"tv",ms.task_key(t)) for t in first])
        self.db.close()
        self.db=ms.connect(self.root/"test.db")
        second=md.select_tasks(self.db,job,"tv",tasks,plan)
        self.assertFalse({x["id"] for x in first}&{x["id"] for x in second[:5]})
        self.assertIn("timeout",second[5]["prior_blocker"])
        ev={k:[] for k in ms.ARRAYS}
        part={k:[] for k in ms.ARRAYS}
        part["feed_triage"]=[dict(entry_ids=["1"]),dict(entry_ids=["99"])]
        part["discovery_candidates"]=[dict(url="https://example.test/news?utm_source=one",decision="include")]
        md.merge_part(ev,part,tasks)
        part["discovery_candidates"]=[dict(url="https://example.test/news",decision="exclude")]
        md.merge_part(ev,part,tasks)
        self.assertEqual(ev["feed_triage"],[dict(entry_ids=["1"])])
        self.assertEqual([x["decision"] for x in ev["discovery_candidates"]],["include"])

    def test_source_change_and_prior_success(self):
        url="https://agency.test/law"
        text=self.root/"text"
        ms.write(text,"The previous reviewed text of the law")
        source=dict(url=url,title="PDF original document",status="success",text_path=str(text),
                    sha256="A",text_sha256=ms.digest(text),last_modified="v1")
        check=dict(id="doc",modes=["source"],bucket="ai_p0_full_weekly",source_urls=[url],window=WINDOW)
        plan=dict(feeds=[],pending_candidates=[],followups=[],source_snapshots=[source],checks=[check],run_end_kst=END)
        self.assertFalse(ms.prepare_changes(self.db,plan,"regulation"))
        ev={key:[] for key in ms.ARRAYS}
        review=dict(url=url,excerpt=ms.load(text),assessment="검토 완료",full_review=True)
        ev["coverage"]=[dict(plan_id="doc",mode="source",status="success",source_reviews=[review],result_urls=[url])]
        ms.persist(self.db,plan,ev,[],"regulation","fixture")
        plan["run_end_kst"]="2026-12-15 07:00 KST"
        self.assertEqual(len(ms.prepare_changes(self.db,plan,"regulation")),1)
        source["sha256"]="B"
        self.assertFalse(ms.prepare_changes(self.db,plan,"regulation"))
        source["sha256"]="A"
        source["status"]="failed"
        self.assertFalse(ms.prepare_changes(self.db,plan,"regulation"))
        ms.persist(self.db,plan,ev,[dict(id="doc",reason="failed")],"regulation","fixture")
        state=ms.targets(self.db,"regulation")["targets"][0]
        self.assertEqual((state["completed"],state["retry_from"]),(END,PRIOR))
        source["status"]="success"
        plan["followups"]=[dict(id="effective",url=url,due_kst=END)]
        self.assertFalse(ms.prepare_changes(self.db,plan,"regulation"))

    def test_transient_source_error(self):
        hits={}
        class MockSource(BaseHTTPRequestHandler):
            def log_message(self,*args):
                pass
            def do_GET(self):
                hits[self.path]=hits.get(self.path,0)+1
                code=403 if self.path=="/restricted" else 503 if hits[self.path]==1 else 200
                self.send_response(code)
                self.send_header("Content-Type","text/html")
                self.end_headers()
                self.wfile.write(b"<html><body>"+b"Test announcement "*20+b"</body></html>")
        script=self.root/"source.ps1"
        ms.write(script,"""param($Scripts,$Url,$Folder)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $Scripts 'discovery_common.ps1')
. (Join-Path $Scripts 'source_snapshots.ps1')
$rows=@(Get-OfficialSourceSnapshots -Urls @("$Url/transient","$Url/restricted") -Directory $Folder -TimeoutSeconds 3)
$rows | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Folder 'result.json') -Encoding UTF8
""")
        with ThreadingHTTPServer(("127.0.0.1",0),MockSource) as server:
            thread=threading.Thread(target=server.serve_forever,daemon=True)
            thread.start()
            try:
                md.invoke(script,[ms.SCRIPTS,"http://127.0.0.1:"+str(server.server_port),self.root],seconds=25)
            finally:
                server.shutdown()
                thread.join()
        rows=ms.read(self.root/"result.json")
        self.assertEqual(hits,{"/restricted":1,"/transient":2})
        self.assertCountEqual([(r["status"],r["attempts"]) for r in rows],[("success",2),("failed",1)])
        self.assertEqual(next(r["first_error"] for r in rows if r["attempts"]==2),"HTTP_503")

    def test_both_plans_cover_the_original(self):
        history=self.root/"history.json"
        ms.write(history,dict(previous_discovery_validated=True,previous_handoff=PREV,published_commit="a"*40))
        sets={}
        feed_ids={}
        for lane in ("all","regulation","tv"):
            dest=self.root/(lane+".json")
            md.invoke("build_discovery_inputs.ps1",["-RepoRoot",ms.ROOT,"-HistoryPath",history,
                "-WindowStartKst",PRIOR,"-RunEndKst",END,"-OutputPath",dest,"-Offline","-Lane",lane])
            p=ms.read(dest)
            sets[lane]={(c["id"],mode,tuple(c.get("required_queries",[])),tuple(c["source_urls"])) for c in p["checks"] for mode in c["modes"]}
            feed_ids[lane]={f["url"] for f in p["feeds"]}
            if lane=="tv":
                self.assertFalse(any("ftc.gov" in u for u in feed_ids[lane]))
                self.assertTrue(any("site:appleinsider.com" in q for c in p["checks"] for q in c.get("required_queries",[])))
            if lane=="regulation":
                self.assertTrue(any("ftc.gov" in u for u in feed_ids[lane]))
        self.assertEqual(feed_ids["all"],feed_ids["tv"]|feed_ids["regulation"])
        self.assertFalse(feed_ids["tv"]&feed_ids["regulation"])
        self.assertEqual(sets["all"],sets["tv"]|sets["regulation"])
        self.assertFalse(sets["tv"]&sets["regulation"])
        ids=[f["id"] for f in p["feeds"][:2]]
        dest=self.root/"targeted.json"
        state=self.root/"state.json"
        ms.write(state,dict(targets=[dict(id="feed:"+ids[0],completed="2026-12-13 07:00 KST",retry_from=""),
            dict(id="feed:"+ids[1],completed="",retry_from="2026-12-01 07:00 KST")]))
        md.invoke("build_discovery_inputs.ps1",["-RepoRoot",ms.ROOT,"-HistoryPath",history,
            "-WindowStartKst",PRIOR,"-RunEndKst",END,"-OutputPath",dest,"-Offline","-Lane","tv","-TargetStatePath",state])
        self.assertEqual([f["window_start_kst"] for f in ms.read(dest)["feeds"][:2]],
                         ["2026-12-11 07:00 KST","2026-12-01 07:00 KST"])

    def fixture(self,lane):
        folder=self.root/lane
        folder.mkdir()
        p=dict(schema_version=2,offline=False,previous_empty=0,lane=lane,run_end_kst=END,published_commit="a"*40,
               window_start_kst=PRIOR,checks=[],feeds=[],source_snapshots=[],followups=[],pending_candidates=[],deferred_sources=[])
        h=dict(previous_handoff=PREV,published_commit="a"*40,items=[],entity_candidates=[],run_end_kst=END)
        ms.write(folder/"history.json",h)
        if lane=="tv":
            p["feeds"]=[dict(id="feed",url="https://example.test/feed",raw_path="",entries=[],status="no_update",retention_gap=False)]
        queries=[]
        def add(key,bucket):
            queries.append(key)
            p["checks"].append(dict(id=key,bucket=bucket,subject=key,window=WINDOW,modes=["search"],source_urls=[],required_queries=[key]))
        for bucket in md.BUCKETS:
            if bucket.startswith("ai_")!=(lane=="regulation") or bucket=="failed_fallbacks":
                continue
            add(bucket,bucket)
        if lane=="tv":
            for i in range(52):
                add(f"brand_test_{i}","priority_official")
            for key in ("ko_media_etnews","ko_media_zdnet","ko_media_ddaily","ko_tv_commerce"):
                add(key,"lang_ko")
            for key in ("official_samsung_ads","official_amazon_ads"):
                add(key,"priority_official")
            add("en_tv_commerce","priority_rss_media")
        else:
            for country in ("EU","US","KR","UK","CN"):
                for n in range(1,6):
                    add(f"regulation_{country}_T{n}","ai_tier1_t1_t5")
            p["source_snapshots"]=[dict(url="https://agency.test/missing",status="failed",raw_path="")]
            p["deferred_sources"]=[dict(id="weekly",bucket="ai_p0_full_weekly",modes=["source"],source_urls=["https://agency.test/missing"])]
        ms.write(folder/"plan.json",p)
        ev=ms.fresh(p,folder/"plan.json")
        for c in p["checks"]:
            ev["coverage"].append(dict(plan_id=c["id"],check_id=c["id"],window=WINDOW,search_window=WINDOW,checked_at_kst=END,
              bucket=c["bucket"],mode="search",status="success",query_or_url=c["id"],result="Test reviewed",result_urls=["https://example.test/news"]))
        for key in (["audit_regulation"] if lane=="regulation" else ["audit_hardware","audit_platform_services"]):
            queries.append(key)
            ev["coverage"].append(dict(plan_id=key,bucket="audit",mode="search",window=WINDOW,search_window=WINDOW,
                checked_at_kst=END,status="no_update",query_or_url=key,result="Audit",result_urls=["https://example.test/check"]))
        ms.write(folder/"ev.json",ev)
        ms.write(folder/"trace.jsonl",json.dumps(dict(type="item.completed",item=dict(type="web_search",id="stub",action=dict(type="search",queries=queries))))+"\n")
        ms.write(folder/"handoff.txt",md.handoff(p,ev,PREV,SNAP))
        for name in ("2026-12-14.md","latest.md"):
            ms.write(folder/"new_features"/name,report(lane))
        return folder,dict(lane=lane,run_end=END,input=str(folder/"plan.json"),evidence=str(folder/"ev.json"),
            history=str(folder/"history.json"),handoff=str(folder/"handoff.txt"),trace=str(folder/"trace.jsonl"))

    def draft_lane(self):
        folder,args=self.fixture("tv")
        day=md.Day(self.root,dt.datetime(2026,12,14,7,tzinfo=ms.KST),"dry")
        day.job=dict(stamp=STAMP,run_end=END,basis=PRIOR,tip="a"*40)
        lane=md.Lane(day,"tv")
        self.addCleanup(lane.db.close)
        lane.compose_end=ms.now()+dt.timedelta(minutes=20)
        lane.plan=ms.read(args["input"])
        for key,target in (("input",lane.planfile),("evidence",lane.evidence),("history",lane.history),("trace",lane.trace)):
            shutil.copyfile(args[key],target)
        ms.write(lane.manifest,dict(plan=ms.digest(lane.planfile),history=ms.digest(lane.history)))
        with lane.db:
            lane.db.execute("INSERT OR REPLACE INTO metadata VALUES('revision',?)",(day.job["tip"],))
        return lane

    def current_draft(self,lane):
        plan,ev=md.project_review(lane.plan,ms.read(lane.evidence),[])
        mr.project_gaps(plan,ev,[],set())
        return dra.Draft(lane,plan,ev)

    @staticmethod
    def example_article(i):
        url="https://example.test/story/"+str(i)
        c=dict(title="기사 "+str(i),url=url,decision="include",verification="official",verification_urls=[url],
               basis_urls=[url],reason="공식 원문에서 확인",tv_path="TV",reason_code="new")
        r=dict(id=i,decision="include",reason="신규 TV 서비스",section=ed.OTHER,title="업체: 신호 "+str(i),
               relevance="중",importance="하",summary="서비스 공개",locator="사업 안내",fact="신규 TV 서비스")
        return c,r

    def test_draft_end_to_end_resume_and_production_validation(self):
        lane=self.draft_lane()
        attempts=[]
        def writer(folder,tasks,attempt,seconds,phase,feedback,plan,ev):
            attempts.append((attempt,phase))
            if attempt==1:
                ev["entity_review"].append(dict(candidate="예시",entity="예시",reason="이미 확인",decision="exclude"))
                ms.write(folder/"evidence.json",ev)
                return 0
            self.assertIn("date_file",feedback)
            self.assertEqual(ev["entity_review"][0]["entity"],"예시")
            ms.write(folder/"new_features/2026-12-14.md",report("tv"))
            ms.write(folder/f"last_message_{STAMP}_attempt_{attempt}.txt",SNAP)
            return 0
        lane.task_pass=writer
        try:
            lane.compose([])
            self.assertTrue(lane.ready.exists(),ms.read(lane.status))
            self.assertEqual(attempts,[(1,"compose"),(2,"repair")])
            file,_=md.verified(lane.folder)
            self.assertEqual(ms.load(file),report("tv"))
            self.assertEqual(ms.digest(file),ms.digest(file.parent/"latest.md"))
            self.assertEqual(len(md.validation_records(lane.folder/"draft")),4)
            ms.write(file.parent/"latest.md","broken")
            with self.assertRaises(ValueError):
                md.verified(lane.folder)
        finally:
            lane.db.close()

    def test_draft_repeat_across_processes_and_recovery(self):
        lane=self.draft_lane()
        calls=[]
        def no_file(folder,tasks,attempt,*args):
            calls.append(attempt)
            return 0
        lane.task_pass=no_file
        try:
            lane.compose([])
            lane.compose([])
            self.assertEqual(calls,[1,2,3])
            self.assertEqual(ms.read(lane.status)["state"],"repair_blocked")
            self.assertFalse(lane.ready.exists())
            d=self.current_draft(lane)
            self.assertTrue(d.blocked())
            self.assertEqual(ms.read(d.queue)["counts"],{"date_file":1})
            ms.write(d.reports/"2026-12-14.md",report("tv"))
            self.assertFalse(d.blocked())
            self.assertEqual(d.begin(),4)
            resumed=self.current_draft(lane)
            self.assertFalse(resumed.state["in_flight"])
            self.assertEqual(resumed.begin(),5)
            self.assertEqual(ms.load(d.trace),ms.load(lane.trace))
        finally:
            lane.db.close()

    def test_draft_preserves_checkpoint_input_and_report(self):
        lane=self.draft_lane()
        try:
            d=self.current_draft(lane)
            d.prepare()
            p=d.reports/"2026-12-14.md"
            ms.write(p,report("tv"))
            d.ev["entity_review"].append(dict(candidate="영국",entity="영국",reason="지역",decision="exclude"))
            ms.write(d.evfile,d.ev)
            d.begin()
            ms.write(d.evfile,dict(d.ev,entity_review=[]))
            ms.write(p,"")
            d.fail(RuntimeError("partial write"))
            self.assertEqual(ms.read(d.evfile)["entity_review"][0]["candidate"],"영국")
            self.assertEqual(ms.load(p),report("tv"))
            self.assertTrue((d.folder/"invalid_attempt_1.json").exists())
            ms.write(d.evfile,"{")
            self.assertEqual(self.current_draft(lane).ev["entity_review"],d.ev["entity_review"])
            ms.write(d.plan,dict(ms.read(d.plan),lane="regulation"))
            with self.assertRaisesRegex(ValueError,"Draft plan changed"):
                self.current_draft(lane)
            ms.write(d.reports/"2026-12-14_중복.md",report("tv"))
            with self.assertRaisesRegex(ValueError,"중복"):
                dra.selected(d.reports,"2026-12-14")
        finally:
            lane.db.close()

    def test_editor_durable_rows_repair_and_no_automatic_exclusion(self):
        lane=self.draft_lane()
        try:
            d=self.current_draft(lane)
            cases=[self.example_article(i) for i in range(1,4)]
            d.ev["discovery_candidates"]=[c for c,r in cases]
            e=ed.Editor(lane,d.folder)
            packet=e.home/"0001"
            e.save_packet(packet,d.ev["discovery_candidates"])
            one,two,three=[r for c,r in cases]
            rows=[dict(one,section="?? ??"),dict(one,id=17),one,dict(two,decision="exclude",reason="???",
                  reason_code="out_of_scope"),dict(three,decision="exclude",reason_code="no_material_change")]
            ms.write(packet/"decisions.jsonl","{\n"+"\n".join(json.dumps(x) for x in rows))
            e.collect(packet,d.ev)
            self.assertEqual(len(d.ev["items"]),1)
            self.assertEqual(len(ed.pending_candidates(d.ev)),2)
            self.assertEqual(set(c['decision'] for c in d.ev["discovery_candidates"]),{"include"})
            self.assertEqual(len(ms.read(packet/"imported.json")["remaining"]),2)
            d.materialize()
            file=dra.selected(d.reports,d.date)
            self.assertIn("1. **업체: 신호 1**",ms.load(file))
            ms.write(file,ms.load(file).replace("서비스 공개","정확한 표현"))
            restored=self.current_draft(lane)
            restored.materialize()
            self.assertIn("정확한 표현",ms.load(file))
            self.assertEqual(ms.load(file).count("1. **"),1)
            self.assertIn("unfinished",{x["code"] for x in dra.inspect_draft(d.folder,d.date,d.ev,d.history,"tv")})
            with self.assertRaises(ValueError):
                ed.article(dict(cases[0][0],decision="unverified"),one,"tv")
            with self.assertRaises(ValueError):
                ed.article(cases[0][0],dict(one,decision="unverified"),"tv")
            with self.assertRaises(ValueError):
                ed.article(cases[0][0],dict(one,section=ed.MAIN[2]),"tv")
        finally:
            lane.db.close()

    def test_editor_batch_retries_only_missing_rows(self):
        lane=self.draft_lane()
        try:
            d=self.current_draft(lane)
            d.ev["discovery_candidates"]=[self.example_article(i)[0] for i in range(1,13)]
            calls=[]
            def worker(self,path,number,seconds):
                rows=ms.read(path/"editor.json")["rows"]
                calls.append([r["url"] for r in rows])
                saved=[]
                for row in rows:
                    if row["url"].endswith("/3"):
                        continue
                    rec=Workflow.example_article(row["url"].split("/")[-1])[1]
                    saved.append(json.dumps(dict(rec,id=row["id"])))
                ms.write(path/"decisions.jsonl","\n".join(saved))
                return 0
            with patch.object(ed.Editor,"call",worker):
                d.prepare()
                self.current_draft(lane).prepare()
            self.assertEqual(sorted(map(len,calls)),[1,4,8])
            self.assertEqual(len(d.ev["items"]),11)
            self.assertEqual(len(ed.pending_candidates(d.ev)),1)
            self.assertEqual(len(list(dra.report_rows(ms.load(d.reports/"latest.md")))),11)
        finally:
            lane.db.close()

    def test_common_draft_errors_found_together(self):
        title="[영국: AI 위험 대응 정책 발표]"
        history=dict(entity_candidates=[dict(candidate="[영국",titles=[title])],items=[dict(entity_candidate="[영국")])
        ev=dict(entity_review=[dict(candidate="[영국",entity="영국",decision="exclude",reason="지역")],
                discovery_candidates=[],items=[dict(title="업체: TV",section=ed.MAIN[0],sources=[],insights=[dict(label="의미")])])
        self.assertEqual(dra.normalize_entities(history,ev),{"[영국":"영국"})
        self.assertEqual(history["items"][0]["entity_candidate"],"영국")
        self.assertEqual(ev["entity_review"][0]["candidate"],"영국")
        text=report("tv").replace("## 신규 발표 확인 사항\n\n해당 없음",
            "## 신규 발표 확인 사항\n\n1. **업체: TV**\n   - 전략적 의도\n     - 근거는 있으나 시나리오명 누락\n   - 인사이트\n     - 의미: 짧음")
        text=text.replace("## 기타 항목\n\n해당 없음","## 기타 항목\n\n작성 중")
        ms.write(self.root/"new_features/2026-12-14.md",text)
        errors=dra.inspect_draft(self.root,"2026-12-14",ev,history,"tv")
        self.assertTrue({"scenario","short_reason","entity_review","other_format","missing_candidate"}<={e["code"] for e in errors})
        self.assertEqual(len([e for e in errors if e["code"]=="entity_review"]),1)
        body=ed.format_fragment("- 내용\n  - 원문\n- 관련성: 상 (근거)\n- 출처: https://example.test/a")
        self.assertIn("     - 원문\n   - 관련성:",body)
        self.assertIn("   - 출처\n     - [example.test](https://example.test/a)",body)
        self.assertEqual(ed.format_fragment(body),body)

    def test_only_explicit_verified_duplicate_sources_are_linked(self):
        a,b,c=[self.example_article(i)[0] for i in range(1,4)]
        a.update(decision="exclude",reason_code="no_material_change",
                 compared_facts="A "+b["url"]+" B "+c["url"]+" C https://example.test/missing")
        c.update(verification="unverified",decision="unverified")
        ev=dict(discovery_candidates=[a,b,c])
        dra.link_comparisons(ev)
        dra.link_comparisons(ev)
        self.assertEqual(a["basis_urls"],[a["url"],b["url"]])

    def test_unverified_lead_retains_only_its_prior_review_without_promotion(self):
        lead=self.example_article(1)[0]
        current=dict(lead,basis_urls=[],verification_urls=[],verification="unverified",
                     decision="unverified",reason_code="pending_verification",reason="이번 확인 실패")
        missing=dict(current,url="https://example.test/unseen")
        lead["basis_urls"].append("https://example.test/not-checked")
        dra.retain_reviewed_leads(dict(pending_candidates=[lead]),dict(discovery_candidates=[current,missing]))
        self.assertEqual(current["basis_urls"],[lead["url"]])
        self.assertEqual(current["basis_kind"],"previous_review")
        self.assertEqual(current["decision"],"unverified")
        self.assertFalse(current["verification_urls"])
        self.assertFalse(missing["basis_urls"])

    def test_transfer_requires_explicit_tv_exclusion_and_no_repeat_after_review(self):
        lead,row=self.example_article(1)
        plan=dict(checks=[],feeds=[],source_snapshots=[],run_end_kst=END,followups=[],pending_candidates=[])
        ev={name:[] for name in ms.ARRAYS}
        ev["discovery_candidates"]=[lead]
        ms.persist(self.db,plan,ev,[],"tv","retry")
        row.update(decision="exclude",reason_code="out_of_scope",transfer_to="regulation",reason="포괄 AI 규칙")
        c,_,_=ed.article(lead,row,"tv")
        ev["discovery_candidates"]=[c]
        ms.persist(self.db,plan,ev,[],"tv","draft")
        self.assertEqual(list(self.db.execute("SELECT lane FROM leads")),[("tv",)])
        ms.persist(self.db,plan,ev,[],"tv","released",published=True)
        self.assertEqual(list(self.db.execute("SELECT lane FROM leads")),[("regulation",)])
        ms.prepare_changes(self.db,plan,"regulation")
        self.assertEqual(plan["pending_candidates"][0]["decision"],"unverified")
        ev["discovery_candidates"]=plan["pending_candidates"]
        ms.persist(self.db,plan,ev,[],"regulation","released",published=True)
        self.assertFalse(list(self.db.execute("SELECT lane FROM leads")))

    def test_production_validators_and_merge(self):
        hands={}
        for lane in ("tv","regulation"):
            folder,args=self.fixture(lane)
            md.stage(folder,STAMP,"validate",**args)
            hands[lane]=ms.load(folder/"handoff.txt")
            self.assertEqual(len(md.validation_records(folder)),4)
        hand=md.fields(md.combine_handoffs(hands["tv"],hands["regulation"]))
        self.assertTrue(hand["bucket.ai_p0_full_weekly"].endswith(PRIOR))
        self.assertTrue(hand["bucket.ai_tier1_t1_t5"].endswith(END))
        self.assertTrue(hand["bucket.priority_official"].endswith(END))
        self.assertIn(md.LATE,md.assemble(report("tv"),late=True))
        merged=md.assemble(report("tv"),report("regulation"),remaining=1)
        self.assertNotIn(md.PENDING,merged)
        self.assertIn("원문 1건",merged)
        release=self.root/"release"
        for name in ("2026-12-14.md","latest.md"):
            ms.write(release/"new_features"/name,merged)
        md.stage(release,STAMP,"publish",hash=ms.digest(release/"new_features/latest.md"),tip="a"*40,deadline=ms.now().isoformat(),dry_run=True)
        self.assertFalse((release/"pushed.json").exists())
        ms.write(folder/"trace.jsonl","")
        with self.assertRaises(RuntimeError):
            md.stage(folder,STAMP,"validate",**args)

    def test_multiple_validator_failures_reported_without_acceptance(self):
        folder,args=self.fixture("tv")
        ms.write(folder/"handoff.txt","missing")
        ms.write(folder/"trace.jsonl","")
        for name in ("2026-12-14.md","latest.md"):
            ms.write(folder/"new_features"/name,report("tv").replace("## 기타 항목","## 메모"))
        with self.assertRaises(RuntimeError) as failed:
            md.stage(folder,STAMP,"validate",**args)
        for label in ("handoff","format","discovery_validation"):
            self.assertIn("Step "+label+" failed",str(failed.exception))
        self.assertFalse((folder/"verified.json").exists())

    def test_deadline_preserves_tv_even_if_regulation_blocked(self):
        fake=dt.datetime(2026,12,14,8,41,tzinfo=ms.KST)
        day=md.Day(self.root,fake,"dry")
        day.job=dict(stamp=STAMP)
        lane=md.Lane(day,"regulation")
        with patch.object(md,"now",return_value=fake),patch.object(lane,"prepare") as prepare:
            lane.run()
            prepare.assert_not_called()
            self.assertEqual(ms.read(lane.status)["state"],"deadline")
        with self.assertRaises(ValueError):
            md.project_review({"checks":[]},{},[dict(kind="entry",id="rss",bucket="priority_rss_media")])
        failed="https://reg.test/agency|failed|"+PRIOR
        self.assertIn(failed,md.combine_handoffs(PREV,None,"failed_sources="+failed,PREV))

if __name__=="__main__":
    unittest.main(verbosity=2)
