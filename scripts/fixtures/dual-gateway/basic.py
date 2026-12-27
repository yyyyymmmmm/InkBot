#!/usr/bin/env python3
"""Run offline-gateway.py unchanged, naming its authenticated test provider 'basic'."""
import importlib.util
from pathlib import Path

target = Path(__file__).resolve().parents[1] / 'offline-gateway.py'
spec = importlib.util.spec_from_file_location('offline_fixture', target)
fixture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixture)
original = fixture.auth.handler

def named_provider(gateway):
    class Basic(original(gateway)):
        def reply(self, status, body=None, cookie=None):
            path = self.path.partition('?')[0]
            if path == '/api/auth/providers' and status == 200 and isinstance(body, dict):
                body = dict(body,providers=[dict(p, name='basic') for p in body['providers']])
            elif path == '/api/auth/me' and status == 200 and isinstance(body, dict):
                body = dict(body, user_id=gateway.username, provider='basic')
            return super().reply(status,body,cookie)
    return Basic

fixture.auth.handler = named_provider
if __name__ == '__main__':
    fixture.main()
