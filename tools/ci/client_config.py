#!/usr/bin/env python3
"""Validate CI client settings and write Flutter's dart-define JSON format."""

import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit, urlunsplit


SAMPLE = 'sample'
CONFIGURED_LAB = 'configured-lab'
VARIABLES = {
    'TIDETRACE_API': ('CLIENT_REPO_API', True),
    'TIDETRACE_SITE': ('CLIENT_REPO_SITE', True),
    'TIDETRACE_FEEDBACK': ('CLIENT_REPO_FEEDBACK', False),
    'TIDETRACE_MARKET': ('CLIENT_REPO_MARKET', False),
    'TIDETRACE_UPDATES': ('CLIENT_REPO_UPDATES', False),
}
VERSION_NAME = re.compile(
    r'^(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)'
    r'(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$'
)
COMMIT = re.compile(r'^[0-9a-fA-F]{40}$')
DNS_LABEL = re.compile(r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$')
LOCAL_SUFFIXES = ('.local', '.localhost', '.internal', '.lan', '.home', '.corp')


class ClientConfigError(ValueError):
    pass


def version_from_pubspec(path):
    text = path.read_text(encoding='utf-8')
    match = re.search(r'^version:[ \t]*([^\s#]+)[ \t]*(?:#.*)?$', text, re.MULTILINE)
    if match is None:
        raise ClientConfigError('pubspec.yaml must contain one valid version field')
    parts = match.group(1).split('+')
    if len(parts) > 2 or not VERSION_NAME.fullmatch(parts[0]):
        raise ClientConfigError('pubspec.yaml version name is invalid')
    if len(parts) == 2 and re.fullmatch(r'[1-9]\d*', parts[1]) is None:
        raise ClientConfigError('pubspec.yaml build number must be a positive integer')
    return parts[0]


def validate_commit(value):
    if COMMIT.fullmatch(value) is None:
        raise ClientConfigError('GitHub commit must be a 40-character SHA-1 hex digest')
    return value.lower()


def public_https_origin(value, variable):
    if not value or value != value.strip() or any(character.isspace() for character in value):
        raise ClientConfigError(f'{variable} must not be empty or contain whitespace')
    if len(value) > 2048 or not value.isascii() or '\\' in value:
        raise ClientConfigError(f'{variable} must be a plain ASCII HTTPS origin')
    try:
        address = urlsplit(value)
        port = address.port
    except ValueError as error:
        raise ClientConfigError(f'{variable} has an invalid host or port') from error
    if (
        address.scheme != 'https'
        or not address.netloc
        or address.username is not None
        or address.password is not None
        or address.path not in ('', '/')
        or '?' in value
        or '#' in value
        or address.query
        or address.fragment
    ):
        raise ClientConfigError(
            f'{variable} must be an HTTPS root URL without credentials, query or fragment'
        )
    host = address.hostname
    if not host or host.endswith('.') or '%' in host or '@' in address.netloc:
        raise ClientConfigError(f'{variable} has an invalid host')
    host = host.lower()
    try:
        ip = ipaddress.ip_address(host)
    except ValueError:
        ip = None
    if ip is not None:
        if not ip.is_global:
            raise ClientConfigError(f'{variable} must not use a local or non-public address')
    else:
        if (
            host == 'example'
            or host.endswith('.example')
            or host == 'localhost'
            or any(host.endswith(suffix) for suffix in LOCAL_SUFFIXES)
            or '.' not in host
            or len(host) > 253
            or any(DNS_LABEL.fullmatch(label) is None for label in host.split('.'))
            or all(character.isdigit() or character == '.' for character in host)
        ):
            raise ClientConfigError(f'{variable} must use a public DNS name or global IP address')
    if port is not None and not 1 <= port <= 65535:
        raise ClientConfigError(f'{variable} has an invalid port')
    return urlunsplit(('https', address.netloc, '', '', ''))


def build_config(mode, pubspec, commit, repository_values=None):
    config = {
        'TIDETRACE_VERSION': version_from_pubspec(pubspec),
        'TIDETRACE_COMMIT': validate_commit(commit),
    }
    if mode == SAMPLE:
        return config
    if mode != CONFIGURED_LAB:
        raise ClientConfigError(f'Unsupported client configuration mode: {mode}')
    values = repository_values or {}
    channel = values.get('CLIENT_REPO_UPDATE_CHANNEL') or 'direct'
    if channel not in ('direct', 'store'):
        raise ClientConfigError('TIDETRACE_UPDATE_CHANNEL must be direct or store')
    config['TIDETRACE_UPDATE_CHANNEL'] = channel
    for define, (environment, required) in VARIABLES.items():
        value = values.get(environment)
        if required and not value:
            raise ClientConfigError(f'Missing required repository variable: {define}')
        if value:
            config[define] = public_https_origin(value, define)
    return config


def write_config(config, output):
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = output.with_name(output.name + '.tmp')
    temporary.write_text(
        json.dumps(config, ensure_ascii=True, sort_keys=True, separators=(',', ':')) + '\n',
        encoding='utf-8',
        newline='\n',
    )
    temporary.replace(output)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mode', choices=(SAMPLE, CONFIGURED_LAB), required=True)
    parser.add_argument('--pubspec', type=Path, default=Path('apps/tidetrace/pubspec.yaml'))
    parser.add_argument('--commit', default=os.environ.get('GITHUB_SHA', ''))
    parser.add_argument('--output', type=Path, required=True)
    arguments = parser.parse_args(argv)
    try:
        values = None
        if arguments.mode == CONFIGURED_LAB:
            values = {environment: os.environ.get(environment) for environment, _ in VARIABLES.values()}
            values['CLIENT_REPO_UPDATE_CHANNEL'] = os.environ.get('CLIENT_REPO_UPDATE_CHANNEL')
        config = build_config(arguments.mode, arguments.pubspec, arguments.commit, values)
        write_config(config, arguments.output)
    except (ClientConfigError, OSError) as error:
        parser.exit(2, f'client configuration error: {error}\n')
    print(f'Prepared {arguments.mode} client defines; no signing or deployment was performed.')


if __name__ == '__main__':
    main()
