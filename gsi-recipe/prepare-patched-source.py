#!/usr/bin/env python3
"""Prepare and verify the exact checkout for one separate patched TV build."""

import argparse
import hashlib
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

# Project path -> (pinned base revision, [(patch file, SHA-256), ...]). Patches of one project are
# applied in order, one commit each, and must touch different files: each is checked on the base.
PATCHES = {
    'packages/modules/Bluetooth': ('91f49c7bd4d27d157a6a57970cd2331dbd440a78', [
        ('bluetooth-seekwave-sv6160.patch', '47b9d656475894b52efe9da7d45468197aef59b5a53a54af1a61245cdfcf1d19'),
    ]),
    'frameworks/av': ('c312a7accf37b3651974b6aac5a85a097705b82f', [
        ('avc-bitrate-source.patch', '1d677ebec6fbbc9a5874a233b7fc5bdf55b4343df6aa4f87615c009930025f30'),
        ('codec2-no-software-p010.patch', 'bdc94b720612e605b9bd44085f8b5fa661bb99dbc242ef7851ee8221404b7944'),
    ]),
}
IDENTITY = ['-c', 'commit.gpgsign=false', '-c', 'user.name=LineageOS GSI Controller', '-c', 'user.email=lineage-gsi@localhost']
UPSTREAM_SHA256 = '43d2c37294d3d55d926be1403be7f68b20e327a874198d1b5a1da5aa65435341'


def git(path, *args):
    return subprocess.check_output(['git', '-C', str(path), *args], text=True).strip()


def normalized_xml(path):
    tree = ET.parse(path)
    for r in tree.findall('remote'):
        if r.get('name') == 'github' and r.get('fetch') == '..':
            r.set('fetch', 'https://github.com')
    return tree


def projects(tree):
    return {p.get('path', p.get('name')): p for p in tree.findall('project')}


def render(tree):
    return ET.canonicalize(ET.tostring(tree.getroot(), encoding='unicode'), strip_text=True)


def verify(inputs, manifest, src=None):
    baseline = normalized_xml(inputs / 'upstream.xml')
    if src is not None:
        for path, (base, patches) in PATCHES.items():
            repo = src / path
            if git(repo, 'rev-parse', f'HEAD~{len(patches)}') != base or git(repo, 'status', '--porcelain'):
                raise SystemExit(f'Patched revision or worktree failed verification: {path}')
            projects(baseline)[path].set('revision', git(repo, 'rev-parse', 'HEAD'))
    if render(baseline) != render(normalized_xml(manifest)):
        raise SystemExit(f'Resolved manifest does not match expected revisions and metadata: {manifest}')


def check_inputs(inputs):
    if hashlib.sha256((inputs / 'upstream.xml').read_bytes()).hexdigest() != UPSTREAM_SHA256:
        raise SystemExit('Manifest differs from the archived upstream manifest')
    tree = normalized_xml(inputs / 'upstream.xml')
    for path, (base, patches) in PATCHES.items():
        if projects(tree)[path].get('revision') != base:
            raise SystemExit(f'Wrong manifest base revision: {path}')
        for file, digest in patches:
            if hashlib.sha256((inputs / file).read_bytes()).hexdigest() != digest:
                raise SystemExit(f'Patch differs from preflight: {file}')
    return tree


def prepare(inputs, target):
    tree = check_inputs(inputs)
    target.mkdir()
    git(target, 'init', '-b', 'pinned')
    tree.write(target / 'default.xml', encoding='UTF-8', xml_declaration=True)
    git(target, 'add', 'default.xml')
    git(target, *IDENTITY, 'commit', '-m', 'Pinned upstream GSI manifest with absolute fetch URL')


def apply(inputs, src):
    # Check all project bases and all patches before touching any worktree.
    for path, (base, patches) in PATCHES.items():
        repo = src / path
        if git(repo, 'rev-parse', 'HEAD') != base or git(repo, 'status', '--porcelain'):
            raise SystemExit(f'Wrong base revision or dirty worktree: {path}')
        for file, digest in patches:
            patch = inputs / file
            if hashlib.sha256(patch.read_bytes()).hexdigest() != digest:
                raise SystemExit(f'Patch differs from preflight: {file}')
            git(repo, 'apply', '--check', '--index', str(patch))
    for path, (_, patches) in PATCHES.items():
        repo = src / path
        for file, _ in patches:
            patch = inputs / file
            if patch.read_bytes().startswith(b'From '):
                git(repo, *IDENTITY, 'am', str(patch))
            else:
                git(repo, 'apply', '--index', str(patch))
                git(repo, 'diff', '--cached', '--check')
                git(repo, *IDENTITY, 'commit', '-m', 'Handle incomplete SeekWave SV6160 Bluetooth codec reply')
            print(path, git(repo, 'log', '-1', '--format=%H %P %s'))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('action', choices=['check-inputs', 'prepare', 'verify-upstream', 'apply', 'verify-patched'])
    p.add_argument('input', type=Path)
    p.add_argument('target', type=Path, nargs='?')
    p.add_argument('source', type=Path, nargs='?')
    a = p.parse_args()
    if a.action == 'check-inputs':
        check_inputs(a.input.resolve())
        return
    if a.target is None:
        p.error(f'{a.action} requires a target')
    if a.action == 'prepare':
        prepare(a.input.resolve(), a.target)
    elif a.action == 'apply':
        apply(a.input.resolve(), a.target)
    else:
        if a.action == 'verify-patched' and a.source is None:
            p.error('patched verification requires the source checkout')
        verify(a.input, a.target, a.source)


if __name__ == '__main__':
    main()
