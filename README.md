# 일간 TV 모니터링

Samsung TV 경쟁력 관점에서 제품·OS·거실 AI·서비스·규제 변화를 조사해 한국어 보고서를 게시합니다. [최신 보고서](new_features/latest.md)와 [날짜별 이력](new_features/)은 Git에 보관합니다. 메일 발송은 별도 시스템이 담당합니다.

## 새 Windows 환경에서 시작하기

1. Windows x64, Windows PowerShell 5.1, Git, 웹 검색을 사용할 수 있는 Codex CLI를 준비합니다. 예약 작업을 실행할 계정으로 Codex에 로그인합니다. 자동 탐색이 안 되면 `CODEX_BIN`에 `codex.exe`의 절대 경로를 지정합니다.
2. 운영 저장소를 clone하고 `origin`과 게시 대상을 확인합니다. 기본값은 `vdaistrategy03-collab/vdai-daily-monitor`의 `main`입니다. 대상이 다르면 `origin`, `REMOTE_URL`, `BRANCH`를 맞춥니다. 비공개 저장소는 실행 계정에 읽기·쓰기 권한이 필요합니다. GitHub 인증 파일은 기본 `.github-auth.local` 또는 `GITHUB_AUTH_FILE` 경로에 `GITHUB_ID`와 `GITHUB_PAT`를 한 줄씩 `이름=값`으로 둡니다. 인증 정보는 커밋하지 않습니다.
3. 저장소 루트에서 아래 명령을 실행합니다. 첫 명령은 운영본과 같은 Python 3.12.10과 pypdf 7.3.1을 해시 검증 후 `tools/pdf-runtime/`에 설치합니다. 기존 환경이 있으면 검사만 합니다. 두 번째 명령은 임시 폴더에서 모델 호출이나 원격 게시 없이 테스트합니다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\setup_monitor_runtime.ps1
.\tools\pdf-runtime\python.exe -B -X utf8 .\scripts\test_split_monitor.py
```

## 운영 인계

- **기존 조사 상태**는 Git에 포함되지 않습니다. 게시가 끝난 뒤 `logs/cron/monitor.sqlite3`의 SQLite 백업과 마지막 게시의 `run_<stamp>.log`, `last_message_<stamp>_attempt_1.txt`, `evidence_<stamp>.json`을 새 PC의 같은 위치로 안전하게 옮깁니다. `<stamp>`는 `logs/cron/days/<날짜>/publication.json`의 `release_stamp`입니다. 당일 인계라면 이 게시 기록도 함께 옮깁니다. 검증된 인계가 없으면 첫 조사에서 최소 14일을 다시 확인하며, 미해결 출처와 추적 상태 일부가 누락될 수 있습니다.
- **인계 ZIP**을 받았다면 첫 실행 전 새 저장소 루트에 풀어 `logs/cron/`을 복원합니다. 최신 원격 보고서와 인계 기준일이 일치하는지 확인합니다. 이전 PC에서 이후 보고서를 게시했다면 최신 인계 자료를 다시 사용합니다.
- **예약 전환**은 한 PC에서만 실행되도록 합니다. 기존 PC의 예약을 끈 뒤 새 PC에서 아래 두 작업을 만듭니다. `install_monitor_schedule.ps1`은 이미 등록된 두 작업을 갱신할 때 사용합니다. `run_daily_report.sh`는 구형 경로입니다.
- 두 작업 모두 `powershell.exe`에 아래 인수를 지정합니다. 예시 경로는 실제 설치 경로로 바꿉니다. 인수 그대로 실행하면 검증 후 원격에 게시됩니다.

```text
-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "C:\monitor\scripts\run_monitor_day.ps1"
```

| 작업 이름 | 매일 한국 시각 |
|---|---|
| `DailyTvMonitor` | 07:00 |
| `DailyTvMonitorRetry` | 07:10부터 10분마다 8시간 40분, 08:53 추가 확인 |

## 운영 확인

TV를 우선해 규제와 병렬 조사합니다. 조사 목표는 30분이며 작성·검증은 별도입니다. TV는 검증 직후 게시할 수 있습니다. 규제는 08:40 조사 마감, 08:52 검증 마감이며 09:00 발송 전까지 반영합니다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\get_report_status.ps1 -Json
```

- 게시 성공은 `publication.json`과 원격 보고서로 확인합니다. 문제 발생 시 날짜 폴더의 `tv` 또는 `regulation` 아래에서 `status.json`, `resolution.json`, `draft/repair_queue.json`을 차례로 확인합니다.
- 게시 없이 실제 조사를 시험하려면 `run_monitor_day.ps1`에 `-NoPublish -LogDir logs/qa/trial-01`을 붙입니다. 모델 사용량이 발생합니다. 운영 로그와 다른 새 폴더를 사용합니다.
- [에이전트 지침](AGENTS.md) · [TV·규제 분리 실행](docs/split_monitor.md) · [보고서 양식](docs/report_format_reference.md)
