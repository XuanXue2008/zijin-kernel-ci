#!/usr/bin/env python3
"""Poll the zijin CI run until it finishes, printing only state transitions."""
import json, os, time, urllib.request, sys

TOKEN = open(os.path.expanduser('~/.zijin_ci_token')).read().strip()
REPO = 'XuanXue2008/zijin-kernel-ci'
MAX_ITER = int(os.environ.get('MAX_ITER', '90'))
INTERVAL = int(os.environ.get('INTERVAL', '90'))

def g(p):
    r = urllib.request.Request('https://api.github.com' + p)
    r.add_header('Authorization', 'Bearer ' + TOKEN)
    r.add_header('Accept', 'application/vnd.github+json')
    with urllib.request.urlopen(r, timeout=60) as resp:
        return json.loads(resp.read())

def ts():
    return time.strftime('%H:%M:%S')

last_step = None
last_status = None

for i in range(MAX_ITER):
    try:
        run = g(f'/repos/{REPO}/actions/runs?per_page=1')['workflow_runs'][0]
        if run['status'] != last_status:
            print(f"[{ts()}] run #{run['run_number']} -> {run['status']}", flush=True)
            last_status = run['status']
        jobs = g(f"/repos/{REPO}/actions/runs/{run['id']}/jobs")['jobs']
        cur = None
        for j in jobs:
            for s in j['steps']:
                if s['status'] == 'in_progress':
                    cur = s['name']
                if s['status'] == 'completed' and s['conclusion'] == 'failure':
                    print(f"[{ts()}] STEP FAILED: {s['name']}", flush=True)
        if cur and cur != last_step:
            print(f"[{ts()}] step: {cur}", flush=True)
            last_step = cur
        if run['status'] == 'completed':
            print(f"[{ts()}] FINISHED conclusion={run['conclusion']}", flush=True)
            print(f"URL={run['html_url']}", flush=True)
            print(f"RUN_ID={run['id']}", flush=True)
            sys.exit(0 if run['conclusion'] == 'success' else 2)
    except Exception as e:
        print(f"[{ts()}] poll error: {e}", flush=True)
    time.sleep(INTERVAL)

print('TIMEOUT: still running after %d iterations' % MAX_ITER, flush=True)
sys.exit(3)
