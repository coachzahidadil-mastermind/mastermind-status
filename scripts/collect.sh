#!/usr/bin/env bash
# Builds ops.json: real HTTP checks of the public surfaces + the state of the
# private ops repo (backup, restore test, monitor, keep-alive, live-app export).
# Public output only: HTTP codes, timestamps, conclusions. No data, no secrets.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)"
T="${RUNNER_TEMP:-/tmp}"
: > "$T/checks.tsv"

check() { # id url [curl args...]
  local id="$1" url="$2"; shift 2
  local out c t code="" ms="0"
  for i in 1 2 3; do
    out=$(curl -s -o /dev/null -m 25 -w '%{http_code} %{time_total}' "$@" "$url" 2>/dev/null)
    c="${out%% *}"; t="${out##* }"
    code="$c"; ms="$t"
    [ "$c" = "200" ] && break
    sleep 3
  done
  printf '%s\t%s\t%s\t%s\n' "$id" "$url" "${code:-000}" "${ms:-0}" >> "$T/checks.tsv"
}

check app      "https://coachzahidadil-mastermind.github.io/mastermind-forms/app/"
check admin    "https://coachzahidadil-mastermind.github.io/mastermind-forms/admin-panel.html"
check assess   "https://coachzahidadil-mastermind.github.io/mastermind-forms/app/assess/"
check site_ar  "https://mastermind-academy.pages.dev/ar/"
check site_fr  "https://mastermind-academy.pages.dev/fr/"
check book_ar  "https://mastermind-academy.pages.dev/ar/book/"
check book_fr  "https://mastermind-academy.pages.dev/fr/book/"
check store_ar "https://mastermind-academy.pages.dev/ar/store/"
check store_fr "https://mastermind-academy.pages.dev/fr/store/"
check db_app   "https://eerwbqkdhujuehwrbbbg.supabase.co/rest/v1/reels?select=id&limit=1" -H "apikey: $APP_KEY" -H "Authorization: Bearer $APP_KEY"
check domain   "https://mastermindacademyglobal.com/"

api() { curl -s -m 30 -H "Authorization: Bearer $OPS_TOKEN" -H "Accept: application/vnd.github+json" "https://api.github.com$1"; }

api "/repos/$OPS_REPO/actions/workflows/monitor.yml/runs?per_page=6"   > "$T/runs_monitor.json"
api "/repos/$OPS_REPO/actions/workflows/backup.yml/runs?per_page=10"   > "$T/runs_backup.json"
api "/repos/$OPS_REPO/actions/workflows/keepalive.yml/runs?per_page=6" > "$T/runs_keepalive.json"
api "/repos/$OPS_REPO/actions/secrets"                                 > "$T/secrets.json"
api "/repos/$OPS_REPO/commits?path=manual-exports&per_page=30"         > "$T/exports.json"

bid=$(python3 - "$T" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1] + '/runs_backup.json'))
except Exception:
    sys.exit()
for r in d.get('workflow_runs') or []:
    if r.get('conclusion') == 'success' and r.get('event') in ('schedule', 'workflow_dispatch'):
        print(r['id']); break
PY
)
if [ -n "${bid:-}" ]; then
  api "/repos/$OPS_REPO/actions/runs/$bid/jobs" > "$T/backup_jobs.json"
fi

python3 - "$T" <<'PY' > ops.json
import json, os, sys, datetime
T = sys.argv[1]
now = datetime.datetime.now(datetime.timezone.utc)

def L(n):
    try:
        return json.load(open(os.path.join(T, n)))
    except Exception:
        return None

def dt(s):
    if not s:
        return None
    try:
        return datetime.datetime.strptime(s, '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=datetime.timezone.utc)
    except Exception:
        return None

checks = {}
try:
    for line in open(os.path.join(T, 'checks.tsv')):
        i, u, c, ms = line.rstrip('\n').split('\t')
        checks[i] = {'url': u, 'code': int(c) if c.isdigit() else 0, 'ms': int(round(float(ms) * 1000))}
except Exception:
    pass

def run_of(d):
    if not isinstance(d, dict):
        return None
    rs = [r for r in (d.get('workflow_runs') or []) if r.get('event') in ('schedule', 'workflow_dispatch')]
    if not rs:
        return None
    r = rs[0]
    return {'conclusion': r.get('conclusion'), 'status': r.get('status'),
            'started_at': r.get('run_started_at') or r.get('created_at'),
            'finished_at': r.get('updated_at'), 'run_id': r.get('id'), 'url': r.get('html_url')}

backup_runs = L('runs_backup.json')
last_ok = None
for r in (backup_runs or {}).get('workflow_runs') or []:
    if r.get('conclusion') == 'success' and r.get('event') in ('schedule', 'workflow_dispatch'):
        last_ok = {'finished_at': r.get('updated_at'), 'run_id': r.get('id'), 'url': r.get('html_url'), 'conclusion': 'success'}
        break

restore = None
jobs = L('backup_jobs.json')
if isinstance(jobs, dict) and jobs.get('jobs'):
    for st in jobs['jobs'][0].get('steps') or []:
        if 'restore' in (st.get('name') or '').lower():
            restore = {'step': st.get('name'), 'conclusion': st.get('conclusion'), 'finished_at': st.get('completed_at')}
            break

secrets = L('secrets.json')
names = [s.get('name') for s in (secrets or {}).get('secrets') or []] if isinstance(secrets, dict) and 'secrets' in secrets else None

exports = L('exports.json')
export_last = None
export_14d = 0
if isinstance(exports, list) and exports:
    d0 = exports[0]
    c0 = d0.get('commit') or {}
    export_last = {'at': (c0.get('committer') or {}).get('date'), 'url': d0.get('html_url'),
                   'message': (c0.get('message') or '').split('\n')[0][:120]}
    cutoff = now - datetime.timedelta(days=14)
    for c in exports:
        when = dt(((c.get('commit') or {}).get('committer') or {}).get('date'))
        if when and when >= cutoff:
            export_14d += 1

out = {
    'generated_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
    'source': 'mastermind-status/publish.yml',
    'checks': checks,
    'ops': {
        'readable': names is not None,
        'monitor': run_of(L('runs_monitor.json')),
        'backup': {'last_run': run_of(backup_runs), 'last_success': last_ok,
                   'restore_step': restore, 'retention_days': 30},
        'keepalive': run_of(L('runs_keepalive.json')),
        'live_app_export': {'last': export_last, 'count_14d': export_14d},
        'covers_app_db': bool(names and 'DB_URL_APP' in names),
    },
}
json.dump(out, sys.stdout, indent=1, sort_keys=True)
print()
PY

test -s ops.json && echo "ops.json written ($(wc -c < ops.json) bytes)" || { echo "ops.json missing"; exit 1; }
