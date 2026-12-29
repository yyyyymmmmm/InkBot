"""Read-only route hints for InkBot. No HTTP endpoint, credentials or probes."""

import ipaddress
import os
import re
import socket
import sys
from urllib.parse import urlsplit


_PRIVATE = tuple(map(ipaddress.ip_network, ('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16')))
_LABEL = re.compile(r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?')


def _runner():
    # Never initialize a gateway inside a CLI/plugin worker.
    return getattr(sys.modules.get('gateway.run_api'), '_ACTIVE_RUNNER', None)


def _interfaces():
    try:
        import psutil
        stats = psutil.net_if_stats()
        return [entry.address for name, entries in psutil.net_if_addrs().items()
                if name in stats and stats[name].isup
                for entry in entries if entry.family == socket.AF_INET]
    except (ImportError, OSError, RuntimeError, AttributeError):
        return []


def _lan(host, port):
    if not isinstance(host, str) or type(port) is not int or not 1 <= port <= 65535:
        return None
    candidates = set()
    for value in _interfaces() if host == '0.0.0.0' else [host]:
        try:
            address = ipaddress.IPv4Address(value)
        except ValueError:
            continue
        if any(address in network for network in _PRIVATE):
            candidates.add(address)
    if len(candidates) == 1:
        return f'http://{candidates.pop()}:{port}'
    return None


def _remote(value, *, allow_private=False):
    # Only literal HTTPS origins. Reject ambiguous URL syntax before parsing.
    if not isinstance(value, str) or len(value) > 280 or not re.fullmatch(
            r'https://(?:[A-Za-z0-9.-]+|\[[0-9a-fA-F:]+\])(?::[0-9]{1,5})?/?', value):
        return None
    try:
        url = urlsplit(value)
        host, port = url.hostname, url.port
    except ValueError:
        return None
    if not host or len(host) > 253 or port == 0:
        return None
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        labels = host.split('.')
        if (len(labels) < 2 or not all(_LABEL.fullmatch(label) for label in labels)
                or not labels[-1].isalpha() or labels[-1] in ('localhost', 'local', 'internal')
                or host.endswith('.home.arpa')):
            return None
    else:
        private_lan = allow_private and any(address in subnet for subnet in _PRIVATE)
        if not private_lan and (not address.is_global or address.is_multicast or address.is_reserved):
            return None
        host = f'[{address}]' if address.version == 6 else str(address)
    suffix = '' if port in (None, 443) else f':{port}'
    return f'https://{host}{suffix}'


def _routes(runner):
    result = {'version': 1}
    status = getattr(runner, 'webapp_status', None)
    if not isinstance(status, dict) or status.get('state') != 'serving':
        return result
    # Same live mount used by Hermes webapp-status, not a possibly stale config file.
    try:
        state = runner.session_api.app.web.app.state
        if (state.gateway_runner is not runner or state.ui_surface != 'webapp'
                or state.auth_required is not True):
            return result
        host, port = state.bound_host, state.bound_port
    except AttributeError:
        return result
    if lan := _lan(host, port):
        result['lan_url'] = lan
    if remote := _remote(getattr(state, 'listener_public_url', None)):
        result['remote_url'] = remote
        # Only an explicit operator binding of both TLS origins may authorize a
        # handoff. A detected HTTP listener is never a trusted cookie target.
        authorized = _remote(os.getenv('INKBOT_ROUTES_TRUSTED_REMOTE'))
        local = _remote(os.getenv('INKBOT_ROUTES_TRUSTED_LAN'), allow_private=True)
        if authorized == remote and local and local != remote:
            result.update(lan_url=local, trusted_routes=True)
    return result


def discover(params, *, session_id, **_ignored):
    if params != {} or session_id is not None:
        raise ValueError('Expected an empty object without a session')
    return _routes(_runner())


def register(ctx):
    ctx.register_rpc('discover', discover)
