#!/usr/bin/env python3
"""Test-only loopback origin. TLS is terminated here, then plaintext goes only to the offline fixture."""
import argparse
import asyncio
from contextlib import suppress
from pathlib import Path
import json
import ssl
import socket

SAFE_PATHS = {'/api/status', '/api/auth/providers', '/auth/password-login', '/api/auth/me', '/api/auth/ws-ticket', '/auth/logout', '/api/ws'}
SESSION_NAMES = {'hermes_session_at', 'hermes_session_rt', 'hermes_session_provider', 'fake_session'}
PREFIX = '__Host-'

async def header(r):
    raw = await asyncio.wait_for(r.readuntil(b'\r\n\r\n'), 45)
    lines = raw[:-4].decode('latin-1').split('\r\n')
    fields = [s.split(':', 1) for s in lines[1:] if ':' in s]
    return lines[0], [(k.strip().lower(), v.strip()) for k, v in fields]

def pack(line, fields):
    return (line + '\r\n' + ''.join('%s: %s\r\n' % pair for pair in fields) + '\r\n').encode('latin-1')

async def body(r, fields):
    h = dict(fields)
    if 'transfer-encoding' in h:
        raise ValueError('Only Content-Length requests supported')
    n = int(h.get('content-length', 0))
    if not 0 <= n <= 16 * 1024 * 1024:
        raise ValueError()
    return await asyncio.wait_for(r.readexactly(n), 30)

async def forward(r, w):
    while True:
        part = await r.read(65536)
        if not part:
            break
        w.write(part)
        await w.drain()

async def tunnel(r, w, upstream, output):
    tasks = {asyncio.create_task(forward(r, output)), asyncio.create_task(forward(upstream, w))}
    try:
        await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)

async def handle(r, w, port):
    current = None
    try:
        while True:
            line, headers = await header(r)
            method, target, _ = line.split(' ', 2)
            path = target.split('?', 1)[0]
            current = path if path in SAFE_PATHS else 'other'
            if not path.startswith(('/api/', '/auth/')) or method not in {'GET', 'POST', 'PATCH', 'PUT', 'DELETE', 'HEAD'}:
                w.write(b'HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')
                await w.drain()
                print(current, 404, flush=True)
                return
            payload = await body(r, headers)
            cookies = []
            bare = False
            for k, v in headers:
                if k == 'cookie':
                    for part in v.split(';'):
                        name, sep, value = part.strip().partition('=')
                        if not sep:
                            continue
                        if name.startswith(PREFIX) and name[len(PREFIX):] in SESSION_NAMES:
                            cookies.append(name[len(PREFIX):] + '=' + value)
                        elif name in SESSION_NAMES:
                            bare = True
            upgrade = path == '/api/ws' and dict(headers).get('upgrade','').lower() == 'websocket'
            fields = [(k,v) for k,v in headers if k not in {'cookie','authorization','host','connection','proxy-authorization','expect','accept-encoding'}]
            fields.append(('Host', '127.0.0.1:%d' % port))
            fields.append(('Connection', 'Upgrade' if upgrade else 'close'))
            if cookies:
                fields.append(('Cookie','; '.join(cookies)))
            upstream, output = await asyncio.open_connection('127.0.0.1', port)
            try:
                output.write(pack(line, fields) + payload)
                await output.drain()
                status, reply = await header(upstream)
                code = int(status.split()[1])
                if code == 101 and upgrade:
                    w.write(pack(status, reply))
                    await w.drain()
                    print(current, code, 'tls_session', bool(cookies), 'bare_seen', bare, flush=True)
                    current = None
                    await tunnel(r, w, upstream, output)
                    return
                data = await body(upstream, reply)
                if code == 200 and path == '/api/auth/me':
                    me = json.loads(data)
                    data = json.dumps(dict(me, provider='basic', user_id=me['username'])).encode()
                outgoing = []
                for k,v in reply:
                    if k in ('content-length','connection'):
                        continue
                    if k == 'set-cookie':
                        if v.split('=',1)[0] not in SESSION_NAMES:
                            continue
                        v = PREFIX + v + '; Secure'
                    outgoing.append((k,v))
                closing = dict(headers).get('connection','').lower() == 'close'
                outgoing.extend([('Content-Length',str(len(data))),('Connection','close' if closing else 'keep-alive')])
                w.write(pack(status, outgoing) + data)
                await w.drain()
                print(current, code, 'tls_session', bool(cookies), 'bare_seen', bare, flush=True)
                current = None
                if closing:
                    return
            finally:
                output.close()
    except Exception as exc:
        if current:
            print(current, 'failure', type(exc).__name__, flush=True)
    finally:
        w.close()

async def main():
    p = argparse.ArgumentParser()
    p.add_argument('--upstream', type=int, choices=range(9980,9990), default=9980)
    p.add_argument('--cert-dir', type=Path, required=True)
    opts=p.parse_args()
    tls=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version=ssl.TLSVersion.TLSv1_2
    tls.set_alpn_protocols(['http/1.1'])
    tls.load_cert_chain(str(opts.cert_dir/'server.crt'), str(opts.cert_dir/'server.key'))
    async def accept(reader, writer):
        await handle(reader,writer,opts.upstream)
    addr = ['127.0.0.1', '::1'] if socket.has_ipv6 else '127.0.0.1'
    server = await asyncio.start_server(accept,addr,9943,ssl=tls)
    print('Ready https://127.0.0.1:9943', flush=True)
    async with server:
        await server.serve_forever()
if __name__=='__main__':
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
