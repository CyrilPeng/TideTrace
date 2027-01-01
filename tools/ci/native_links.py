#!/usr/bin/env python3
"""Inject a validated public site host into native deep-link declarations."""

import argparse
import ipaddress
import json
from pathlib import Path
from urllib.parse import urlsplit

from client_config import ClientConfigError, public_https_origin


PLACEHOLDER = 'tidetrace.example'
TARGETS = {
    'android/app/src/main/AndroidManifest.xml': 3,
    'ios/Runner/Runner.entitlements': 1,
    'macos/Runner/DebugProfile.entitlements': 1,
    'macos/Runner/Release.entitlements': 1,
}


def deep_link_host(origin):
    normalized = public_https_origin(origin, 'TIDETRACE_SITE')
    address = urlsplit(normalized)
    host = address.hostname or ''
    try:
        ipaddress.ip_address(host)
    except ValueError:
        pass
    else:
        raise ClientConfigError('TIDETRACE_SITE deep links require a public DNS name')
    if address.port not in (None, 443):
        raise ClientConfigError('TIDETRACE_SITE deep links require the default HTTPS port')
    return host


def configure(root, origin):
    host = deep_link_host(origin)
    replacements = []
    for name, expected in TARGETS.items():
        path = root / name
        text = path.read_text(encoding='utf-8')
        if text.count(PLACEHOLDER) != expected:
            raise ClientConfigError(f'Unexpected deep-link placeholders in {name}')
        if host in text:
            raise ClientConfigError(f'Native deep links are already configured in {name}')
        replacements.append((path, text.replace(PLACEHOLDER, host)))
    for path, text in replacements:
        path.write_text(text, encoding='utf-8', newline='\n')
    return host


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--defines', type=Path, required=True)
    parser.add_argument('--root', type=Path, required=True)
    arguments = parser.parse_args(argv)
    try:
        defines = json.loads(arguments.defines.read_text(encoding='utf-8'))
        if not isinstance(defines, dict) or not isinstance(defines.get('TIDETRACE_SITE'), str):
            raise ClientConfigError('Configured native links require TIDETRACE_SITE')
        host = configure(arguments.root, defines['TIDETRACE_SITE'])
    except (ClientConfigError, OSError, json.JSONDecodeError) as error:
        parser.exit(2, f'native deep-link configuration error: {error}\n')
    print(f'Configured native deep links for {host}; no signing or deployment was performed.')


if __name__ == '__main__':
    main()
