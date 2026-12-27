#!/usr/bin/env python3
"""Loopback relay for a disposable simulator. POST /away closes all LAN sockets. POST /home resumes LAN."""
import asyncio
from contextlib import suppress

LOCAL = '127.0.0.1'

async def pipe(source, dest):
    while True:
        chunk = await source.read(65536)
        if not chunk:
            return
        dest.write(chunk)
        await dest.drain()

class LAN:
    def __init__(self):
        self.listener = None
        self.connections = set()
        self.serial = asyncio.Lock()

    async def route(self, reader, writer):
        upstream = None
        if self.listener is None:
            writer.close()
            return
        self.connections.add(writer)
        try:
            upstream_reader, upstream = await asyncio.open_connection(LOCAL, 9980)
            work = [asyncio.create_task(pipe(reader, upstream)), asyncio.create_task(pipe(upstream_reader,writer))]
            try:
                await asyncio.wait(work,return_when=asyncio.FIRST_COMPLETED)
            finally:
                for t in work:
                    t.cancel()
                await asyncio.gather(*work,return_exceptions=True)
        except OSError:
            pass
        finally:
            self.connections.discard(writer)
            if upstream is not None:
                upstream.close()
            writer.close()

    async def toggle(self, is_home):
        async with self.serial:
            if is_home and self.listener is None:
                self.listener = await asyncio.start_server(self.route, LOCAL, 9942, reuse_address=True)
            if not is_home and self.listener is not None:
                current, self.listener = self.listener, None
                current.close()
                for writer in list(self.connections):
                    writer.transport.abort()
                await current.wait_closed()
            print('LAN active' if is_home else 'LAN disconnected', flush=True)

    async def control(self, reader, writer):
        try:
            headers=await asyncio.wait_for(reader.readuntil(b'\r\n\r\n'),5)
            method, path, _ = headers.split(b'\r\n',1)[0].split(b' ',2)
            hosts=[s.split(b':',1)[1].strip().lower() for s in headers.split(b'\r\n') if s.lower().startswith(b'host:')]
            if method == b'POST' and path in (b'/home', b'/away') and hosts == [b'127.0.0.1:9944'] and b'\r\norigin:' not in headers.lower():
                for entry in headers.split(b'\r\n'):
                    if entry.lower().startswith(b'content-length:'):
                        n=int(entry.split(b':',1)[1])
                        if not 0 <= n <= 1024:
                            raise ValueError()
                        await asyncio.wait_for(reader.readexactly(n),5)
                await self.toggle(path == b'/home')
                status, payload = b'200 OK', b'{"ok":true}'
            else:
                status, payload = b'404 Not Found', b'{"ok":false}'
            writer.write(b'HTTP/1.1 '+status+b'\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: '+str(len(payload)).encode()+b'\r\n\r\n'+payload)
            await writer.drain()
        except (OSError,ValueError,asyncio.TimeoutError,asyncio.IncompleteReadError,asyncio.LimitOverrunError):
            pass
        finally:
            writer.close()

async def main():
    relay = LAN()
    control = await asyncio.start_server(relay.control, LOCAL, 9944)
    async with control:
        await relay.toggle(True)
        await control.serve_forever()

if __name__ == '__main__':
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
