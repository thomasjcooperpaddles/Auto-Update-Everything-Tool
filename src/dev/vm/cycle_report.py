# cycle_report.py - summarise one VM cycle folder (dev only).
# Usage: python -I cycle_report.py <cycle folder> [--all]
# Prints, per tool run: exit code, minutes per stage, event counts, every
# error/failed event, then for each fault in broken.json (when present) the
# events that mention it, so "did the tool see / fix / report it" can be read
# without opening 300-event logs by hand.
import json, os, re, sys
from datetime import datetime

KEYS = {
    'wu-service-disabled': r'wuauserv|80070422|Windows Update service',
    'bits-disabled': r'\bBITS\b',
    'defender-signatures-removed': r'signature',
    'system-restore-off': r'restore point|System Protection|ComputerRestore',
    'privacy-worst': r'AllowTelemetry|AdvertisingInfo|BingSearch|Start_TrackProgs|DODownloadMode|DiagTrack',
    'temp-junk': r'temp cleanup|aut-junk',
    'startup-clutter': r'updsvc|SysHelper|GoogleUpdateTaskUserCore|AdobeUpdateHelper',
    'dns-dead': r'10\.255\.255|offline|DNS',
    'winhttp-proxy-dead': r'WinHTTP|8899',
    'user-proxy-dead': r'ProxyEnable|ProxyServer|8899',
    'firewall-off': r'[Ff]irewall.*(profile|[Ee]nabled|off)|EnableFirewall',
    'hosts-hijack': r'hosts|paypal|windowsupdate\.com',
    'w32time-disabled': r'W32Time|clock|w32tm',
    'sfc-file-corrupt': r'calc\.exe|sfc|integrity|RestoreHealth',
    'device-disabled-by-user': r'PS/2|Code 22|device',
    'svc-stopped-CryptSvc': r'CryptSvc',
    'svc-stopped-Spooler': r'Spooler',
    'svc-stopped-Themes': r'Themes',
    # 2026-12-06 variants 6-12, normal-machine scenarios 21-23
    'time-sync-off': r'W32Time|clock|w32tm|time sync',
    'network-dns-dead': r'DNS|offline',
    'wu-datastore-corrupt': r'DataStore|datastore|component reset|8024',
    'wu-download-junk': r'SoftwareDistribution|component reset|Download',
    'reboot-flag-stuck': r'RebootRequired|restart|reboot',
    'wu-policy-dead-wsus': r'WUServer|WSUS|wsus|update server|8024401|80072ee',
    'wu-policy-auto-off': r'NoAutoUpdate|automatic update',
    'wu-paused': r'[Pp]ause',
    'disk-almost-full': r'free|space|LowSystemSpace',
    'svc-disabled-Spooler': r'Spooler',
    'svc-disabled-Audiosrv': r'Audiosrv|[Aa]udio',
    'svc-disabled-WSearch': r'WSearch|[Ss]earch',
    'svc-disabled-SysMain': r'SysMain',
    'pagefile-off': r'[Pp]age ?file|PagingFiles',
    'defender-realtime-off': r'[Rr]eal-?[Tt]ime',
    'smartscreen-off': r'SmartScreen',
    'uac-off': r'EnableLUA|UAC',
    'crash-settings': r'bugcheck|BugCheck|Kernel-Power|unexpected|1001\b',
    'audio-driver-disabled': r'HdAudAddService|[Aa]udio|Code \d+',
    'apps-running-at-logon': r'running|close|in use',
    'winget-source-removed': r'source',
    'winget-pin': r'[Pp]in',
    'store-autoupdate-off': r'Store|AutoDownload',
}

def ts(s):
    return datetime.strptime(s[:19], '%Y-%m-%dT%H:%M:%S')

def load(path):
    out = []
    with open(path, encoding='utf-8-sig') as f:
        for line in f:
            line = line.strip()
            if line:
                try: out.append(json.loads(line))
                except ValueError: pass
    return out

def short(e, n=260):
    m = (e.get('message') or '')
    t = e.get('target') or ''
    s = '%s %-8s %-10s %s :: %s' % (e.get('stage'), e.get('kind'), (e.get('module') or '')[:10], t[:60], m)
    return s[:n]

def main():
    root = sys.argv[1]
    show_all = '--all' in sys.argv
    faults = []
    bj = os.path.join(root, 'broken.json')
    if os.path.exists(bj):
        faults = json.load(open(bj, encoding='utf-8-sig')).get('faults', [])
    cs = os.path.join(root, 'cycle-summary.json')
    if os.path.exists(cs):
        s = json.load(open(cs, encoding='utf-8-sig'))
        print('cycle', s.get('cycle'), 'snapshot', s.get('snapshot'), 'audit exit', (s.get('audit') or {}).get('exit'),
              'auto', [ {k: v for k, v in a.items() if k != 'runs'} for a in s.get('auto') or [] ], 'pre_auto_restart', s.get('pre_auto_restart'))
    seen = set()
    for leg in ('audit', 'auto'):
        ld = os.path.join(root, leg, 'logs')
        if not os.path.isdir(ld): continue
        for run in sorted(os.listdir(ld)):
            if run in seen: continue   # the auto leg's copy of logs\ also holds the audit run
            seen.add(run)
            ev_path = os.path.join(ld, run, 'events.jsonl')
            if not os.path.exists(ev_path): continue
            ev = load(ev_path)
            sm = os.path.join(ld, run, 'summary.json')
            code = json.load(open(sm, encoding='utf-8-sig')).get('exit_code') if os.path.exists(sm) else None
            print('\n=== %s %s: exit %s, %d events' % (leg, run, code, len(ev)))
            # Minutes = the gaps between events, each counted to the earlier event's
            # stage - so a resumed run doesn't stretch a stage over the restart, and a
            # clock jumping back counts 0, not negative. Gaps over 3 h (restart, clock
            # jumping forward) are listed instead. After a stage's own "finished" /
            # "skipped" event, the gaps belong to the next stage.
            st = {}; jumps = []
            prev_k = None; prev_t = None; pending = 0.0
            for e in ev:
                k = e.get('stage')
                t = ts(e['ts'])
                if prev_t is not None:
                    g = (t - prev_t).total_seconds()
                    if g < 0: jumps.append('%s %+.0f min' % (prev_k or k, g / 60))
                    elif g > 3 * 3600: jumps.append('%s gap %.0f min not counted' % (prev_k or k, g / 60))
                    elif prev_k in st: st[prev_k] += g
                    else: pending += g
                if k != 'EXEC':
                    st.setdefault(k, 0.0)
                    if prev_k is None: st[k] += pending; pending = 0.0
                    done = e.get('module') == 'Orchestrator' and ('stage finished' in str(e.get('message')) or e.get('kind') == 'skipped')
                    prev_k = None if done else k
                prev_t = t
            print('  minutes: ' + ', '.join('%s %.1f' % (k, v / 60) for k, v in st.items()))
            if jumps: print('  clock jumps / gaps: ' + '; '.join(jumps))
            kinds = {}
            for e in ev: kinds[e.get('kind')] = kinds.get(e.get('kind'), 0) + 1
            print('  kinds:', kinds)
            for e in ev:
                if e.get('kind') in ('error', 'failed') or (show_all and e.get('kind') in ('touched', 'fixed', 'skipped')):
                    print('  !', short(e, 400))
            for f in faults:
                pat = KEYS.get(f['id'])
                if not pat: continue
                hits = [e for e in ev if re.search(pat, json.dumps(e, ensure_ascii=True))]
                print('  [%s] %d event(s)' % (f['id'], len(hits)))
                for e in hits[:8]:
                    print('      ', short(e, 300))

if __name__ == '__main__':
    main()
