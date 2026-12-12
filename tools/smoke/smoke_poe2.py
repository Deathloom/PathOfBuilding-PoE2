#!/usr/bin/env python3
# cspell:ignore tempfile mkdtemp Deathloom Orbhoarder luajit luautf
"""Deathloom fork: smoke test of the headless commands Orbhoarder sends in PoE2
(src/ImpactServer.lua and src/SyncServer.lua) inside this repo, against
tools/smoke/poe2.xml. Ported from the PoE1 fork's tools/smoke/smoke_poe2.py, which
had to copy the files into an upstream PoB-PoE2 checkout; here they are native.

  Windows (CI):  python tools/smoke/smoke_poe2.py
  Linux:         python3 tools/smoke/smoke_poe2.py --luajit
                 (needs luajit + the luautf8 rock)
"""
import json, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LUAJIT = '--luajit' in sys.argv
SRC = os.path.join(ROOT, 'src')
if LUAJIT:
    cmd = ['luajit', 'ImpactServer.lua']
    env = dict(os.environ, LUA_PATH='../runtime/lua/?.lua;../runtime/lua/?/init.lua;;')
else:
    cmd = [os.path.join(ROOT, 'runtime', 'PoBHeadless.exe'), 'ImpactServer.lua']
    env = dict(os.environ)

BUILD = os.path.join(ROOT, 'tools', 'smoke', 'poe2.xml')
RING = '\n'.join([
    'Item Class: Rings', 'Rarity: Rare', 'Smoke Loop', 'Iron Ring', '--------',
    'Item Level: 80', '--------', '+60 to maximum Life', '+40% to Lightning Resistance', '+30 to Strength',
])
reqs = [
    ('load', {'path': BUILD}),
    ('info', {}),
    ('impact', {'item': RING}),
    ('gear', {}),
    ('runes', {'slot': 'Boots'}),
    ('runes', {'slot': 'Boots', 'socket': 2, 'names': ['Glacial Rune', 'Storm Rune', 'Desert Rune', 'Not A Rune']}, 'runeOptions'),
    ('loadouts', {}),
    ('gems', {}),
    ('supports', {'limit': 10}),
    ('craftBases', {}),
    ('craftMods', {'base': 'Vile Robe', 'ilvl': 82}),
    ('craftMods', {'base': 'Sapphire Ring', 'ilvl': 82}, 'craftModsRing'),
    ('tree', {}),
    ('treeMap', {}),
    ('plan', {'level': 25, 'questPoints': 4}),
    ('edit', {'path': BUILD, 'ops': [
        {'op': 'newLoadout', 'spec': 1, 'itemSet': 1, 'skillSet': 1, 'title': 'Smoke loadout'},
        {'op': 'copySet', 'kind': 'tree', 'id': 1},
        {'op': 'gem', 'skillSet': 1, 'group': 1, 'gem': 1, 'level': 3, 'quality': 10},
    ]}),
    ('equipped', {'file': BUILD, 'name': 'Smoke'}, 'equippedFile'),
    ('impact', {'item': RING}, 'impactLive'),
    ('clearEquipped', {}),
    ('buildPlannerExport', {'xml': open(BUILD, encoding='utf-8').read(), 'name': 'Smoke', 'author': 'Smoke'}),
    ('quit', {}),
]
stdin = ''.join(json.dumps({'id': i + 1, 'cmd': r[0], **r[1]}) + '\n' for i, r in enumerate(reqs))
proc = subprocess.run(cmd, cwd=SRC, input=stdin, capture_output=True, text=True, encoding='utf-8', errors='replace', env=env, timeout=900)

replies, ready = {}, None
for line in proc.stdout.splitlines():
    if line.startswith('@pob '):
        r = json.loads(line[5:])
        if r.get('id'):
            replies[r['id']] = r
        elif r.get('ready'):
            ready = r

def nonempty(v):
    return bool(v) and v != {}

CHECKS = {
    'load': lambda r: (r.get('build') or {}).get('className') == 'Witch',
    'impact': lambda r: nonempty(r.get('compares')) and any(s.get('stat') == 'Life' for c in r['compares'] for s in c.get('summary') or []),
    'gear': lambda r: len(r.get('items') or []) == 3
                      and any(i.get('sockets') == 2 and 'Sockets: S S' in i.get('text', '') and '(rune)' in i.get('text', '')
                              for i in r.get('items') or []),
    'runes': lambda r: r.get('sockets') == 2 and (r.get('runes') or [None])[0] == 'Desert Rune'
                       and any(s.get('stat') == 'FireResist' for s in ((r.get('current') or [{}])[0].get('summary') or [])),
    'runeOptions': lambda r: sorted(o.get('name') for o in r.get('options') or []) == ['Desert Rune', 'Glacial Rune', 'Storm Rune'],
    'loadouts': lambda r: nonempty(r.get('loadouts')),
    'gems': lambda r: any(g.get('name') == 'Rolling Slam' for grp in r.get('groups') or [] for g in grp.get('gems') or []),
    'supports': lambda r: r.get('tried', 0) > 5 and r.get('stat') in ('CombinedDPS', 'MinionDPS')
                          and 0 < len(r.get('options') or []) <= 10
                          and all(o.get('new', 0) > o.get('old', 0) and o.get('name') for o in r['options']),
    'craftBases': lambda r: len(r.get('bases') or []) > 100
                            and any(b.get('type') == 'Crossbow' for b in r['bases']),
    'craftMods': lambda r: r.get('game') == 'poe2' and r.get('bone') == 'Rib' and len(r.get('mods') or []) > 40
                           and nonempty(r.get('desecrated')) and nonempty(r.get('essences'))
                           and all(e.get('type') in ('Prefix', 'Suffix') for e in r['essences']),
    'craftModsRing': lambda r: r.get('bone') == 'Collarbone' and len(r.get('mods') or []) > 30
                               and any(e.get('perfect') for e in r.get('essences') or []),
    'tree': lambda r: nonempty((r.get('tree') or {}).get('nodes')),
    'treeMap': lambda r: len((r.get('layout') or {}).get('nodes') or []) > 1000
                         and len((r.get('layout') or {}).get('links') or []) > 1000
                         and nonempty((r.get('alloc') or {}).get('ids')),
    'plan': lambda r: nonempty(r.get('order')) and nonempty(r.get('phases')),
    'edit': lambda r: 'Smoke loadout' in (r.get('xml') or '') and '<PathOfBuilding2>' in (r.get('xml') or ''),
    'equippedFile': lambda r: (r.get('equipped') or {}).get('fromFile') is True,
    'buildPlannerExport': lambda r: nonempty(r.get('files'))
                                    and all(f.get('fileName', '').endswith('.build') and '"passives"' in (f.get('text') or '')
                                            for f in r['files']),
    'impactLive': lambda r: nonempty(r.get('compares')) and nonempty((r.get('equipped') or {}).get('compares')),
}

failed = 0
if not ready or ready.get('fork') != 'deathloom':
    print(f'FAIL ready: {json.dumps(ready)[:300]}'); failed += 1
else:
    print(f'ok   ready (PoB-PoE2 {ready.get("version")})')
for i, req in enumerate(reqs):
    c = req[2] if len(req) > 2 else req[0]
    r = replies.get(i + 1)
    if r is None:
        print(f'FAIL {c}: no reply'); failed += 1; continue
    if not r.get('ok'):
        print(f'FAIL {c}: {r.get("error")}'); failed += 1; continue
    check = CHECKS.get(c)
    if check and not check(r):
        print(f'FAIL {c}: empty or unexpected answer: {json.dumps(r)[:300]}'); failed += 1; continue
    print(f'ok   {c}')
if failed:
    print('--- stderr (tail) ---')
    print('\n'.join(l for l in proc.stderr.splitlines() if not l.startswith('missing node'))[-3000:])
    sys.exit(1)
print(f'All {len(reqs)} commands answered.')

# Build sharing in PoE2: Orbhoarder runs SyncServer.lua with --user <PoB-PoE2 user folder>
# and its own BuildSync.json (root "poe2"). Offline check: it starts on PoB-PoE2's
# runtime, reads that file, and configure writes it back (no GitHub requests).
import tempfile
user = tempfile.mkdtemp(prefix='pob2-user-')
builds = os.path.join(user, 'Builds') + '/'
os.makedirs(os.path.join(user, 'Builds'))  # PoB-PoE2 makes it; SyncServer only adds the player folder
with open(os.path.join(user, 'BuildSync.json'), 'w', encoding='utf-8') as f:
    json.dump({'settings': {'root': 'poe2', 'player': '', 'repoPrefix': 'builds-'}, 'prefs': {'autoSync': False}, 'state': {}, 'buildPath': builds}, f)
sync_cmd = (['luajit'] if LUAJIT else [cmd[0]]) + ['SyncServer.lua', '--documents', user, '--user', user + os.sep]
sync_reqs = [('status', {}), ('configure', {'player': 'Smoke', 'autoSync': False}), ('status', {}), ('quit', {})]
stdin = ''.join(json.dumps({'id': i + 1, 'cmd': r[0], **r[1]}) + '\n' for i, r in enumerate(sync_reqs))
sync_proc = subprocess.run(sync_cmd, cwd=SRC, input=stdin, capture_output=True, text=True, encoding='utf-8', errors='replace', env=env, timeout=300)
sync_replies, sync_ready = {}, None
for line in sync_proc.stdout.splitlines():
    if line.startswith('@pob '):
        r = json.loads(line[5:])
        if r.get('id'):
            sync_replies[r['id']] = r
        elif r.get('ready'):
            sync_ready = r
SYNC_CHECKS = [
    ('ready', lambda: sync_ready and sync_ready.get('fork') == 'deathloom'),
    ('status', lambda: sync_replies.get(1, {}).get('ok') and sync_replies[1]['settings'].get('root') == 'poe2' and sync_replies[1].get('buildPath') == builds
        and isinstance(sync_replies[1].get('credAvailable'), bool)),
    ('configure', lambda: sync_replies.get(2, {}).get('ok')),
    ('status after configure', lambda: sync_replies.get(3, {}).get('ok') and sync_replies[3]['settings'].get('player') == 'Smoke' and sync_replies[3]['settings'].get('root') == 'poe2'),
    ('BuildSync.json written', lambda: json.load(open(os.path.join(user, 'BuildSync.json'), encoding='utf-8'))['settings'].get('player') == 'Smoke'),
    ('player folder made', lambda: os.path.isdir(os.path.join(user, 'Builds', 'Smoke'))),
]
sync_failed = 0
for name, check in SYNC_CHECKS:
    try:
        good = bool(check())
    except Exception as e:
        good = False
        name += f' ({e})'
    print(('ok   sync ' if good else 'FAIL sync ') + name)
    sync_failed += 0 if good else 1
if sync_failed:
    print(json.dumps(sync_replies)[:1500])
    print('--- stderr (tail) ---')
    print(sync_proc.stderr[-3000:])
    sys.exit(1)
print('Build sync (PoE2) answered.')
