#!/usr/bin/env python3
"""Short version of an iOS crash report (.ips): reason and where. Usage: read-ios-crash.py <file.ips>"""
import json
import sys

head, body = open(sys.argv[1]).read().split('\n', 1)
r = json.loads(body)
print(json.loads(head).get('os_version'), r.get('exception'), r.get('termination'), r.get('asi'))
print('reason:', r.get('lastExceptionBacktrace') and 'uncaught Objective-C exception')
images = r.get('usedImages', [])
frames = r.get('lastExceptionBacktrace') or next((t['frames'] for t in r['threads'] if t.get('triggered')), [])
for f in frames[:25]:
    name = images[f['imageIndex']].get('name', '?') if f.get('imageIndex', -1) < len(images) else '?'
    print(f"  {name}  {f.get('symbol', hex(f.get('imageOffset', 0)))} + {f.get('symbolLocation', 0)}")
