"""Separate, resumable Git checkpoints for a verified Nexo PASS (Python 3.9)."""
import contextlib
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import tempfile
import zipfile
import nexo_publish_checkpoint as publication


class CheckpointError(RuntimeError):
    pass


def require(ok, code):
    if not ok:
        raise CheckpointError(code)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def encode(value):
    return (json.dumps(value, indent=2, sort_keys=True, ensure_ascii=False) + '\n').encode()


def load(path):
    return json.loads(Path(path).read_bytes())


def atomic(path, raw, mode=0o600):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    require(not path.is_symlink(), 'WRITE_TARGET_IS_SYMLINK:' + path.name)
    fd, name = tempfile.mkstemp(prefix='.nexo-checkpoint-', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(raw)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(name, mode)
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def safe_relative(value):
    require(isinstance(value, str) and value and '\x00' not in value and '\n' not in value,
            'INVALID_RELATIVE_PATH')
    p = PurePosixPath(value)
    require(not p.is_absolute() and '..' not in p.parts and str(p) == value,
            'INVALID_RELATIVE_PATH')
    require('.git' not in p.parts, 'GIT_INTERNAL_PATH_REJECTED')
    return value


def regular(root, rel):
    p = root / safe_relative(rel)
    for item in [p] + list(p.parents):
        if item == root:
            break
        require(not item.is_symlink(), 'SOURCE_SYMLINK:' + rel)
    require(p.is_file() and stat.S_ISREG(p.stat().st_mode), 'SOURCE_MISSING:' + rel)
    require(root.resolve() in p.resolve().parents, 'SOURCE_OUTSIDE_REPOSITORY:' + rel)
    return p


def normalized_remote(value):
    # Only the three explicit repository identities in the packet are accepted.
    from urllib.parse import urlsplit
    if '://' in value:
        u = urlsplit(value)
        return (u.hostname or '').lower() + '/' + u.path.lstrip('/').removesuffix('.git')
    m = re.fullmatch(r'(?:[^@]+@)?([^:]+):(.+)', value)
    return (m[1].lower() + '/' + m[2].removesuffix('.git')) if m else value


def clean_git_env(index=None):
    env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
    env['GIT_TERMINAL_PROMPT'] = '0'
    if index is not None:
        env['GIT_INDEX_FILE'] = str(index)
    return env


def git(root, *args, index=None, raw=False, accepted=(0,), data=None):
    p = subprocess.run(['git', '--literal-pathspecs', '-C', str(root)] + list(args),
                       input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       env=clean_git_env(index), timeout=120)
    # Do not copy potentially secret hook/config output to progress records.
    require(p.returncode in accepted, 'GIT_' + args[0].upper().replace('-', '_') + '_FAILED:' + root.name)
    return p.stdout if raw else p.stdout.decode('utf-8').strip()


def verify_proof(archive, spec):
    archive = Path(archive)
    require(archive.is_file() and not archive.is_symlink(), 'ACCEPTED_EVIDENCE_REQUIRED')
    require(sha(archive.read_bytes()) == spec['proof']['archive_sha256'], 'ACCEPTED_EVIDENCE_CHANGED')
    with zipfile.ZipFile(archive) as z:
        names = z.namelist()
        require(len(names) == len(set(names)) and names, 'EVIDENCE_DUPLICATE_ENTRY')
        prefix = names[0].split('/')[0] + '/'
        for info in z.infolist():
            require(info.filename.startswith(prefix) and not stat.S_ISLNK(info.external_attr >> 16), 'EVIDENCE_UNSAFE_ENTRY')
            safe_relative(info.filename)
        require(z.testzip() is None, 'EVIDENCE_CRC_FAILED')
        manifest = json.loads(z.read(prefix + 'manifest.json'))
        require(len(manifest) == spec['proof']['manifest_count'], 'EVIDENCE_MANIFEST_COUNT_CHANGED')
        require(set(names) == {prefix + k for k in manifest} | {prefix + 'manifest.json'}, 'EVIDENCE_INVENTORY_MISMATCH')
        for path, digest in manifest.items():
            safe_relative(path)
            require(sha(z.read(prefix + path)) == digest, 'EVIDENCE_MEMBER_CHANGED:' + path)
        read = lambda name: json.loads(z.read(prefix + name))
        s = read('SUMMARY.json')
        require(s == spec['proof']['summary'], 'PASS_SUMMARY_CHANGED')
        require(s['result'] in ('PASS', 'WARN') and s['cause'] == spec['cause'] and
                s['stage'] == 'COMPLETE' and s['errors'] == [] and
                s.get(spec['proof'].get('validation_field', 'automated_policy_validation')) == 'PASS' and
                s['temporary_accounts_retired'] is True and s['canonical_fixture_retired'] is True and
                s['current_c_preserved'] is True, 'GENUINE_COMPLETED_PASS_REQUIRED')
        require(sha(z.read(prefix + 'executor.sh')) == spec['proof']['artifact_sha256'], 'ACCEPTED_EXECUTOR_CHANGED')
        j = read('jvm/RESULT.json')
        n = read('native/RESULT.json')
        require(j['result'] == 'PASS' and j['test_count'] == spec['proof']['jvm'], 'JVM_PASS_REQUIRED')
        require(n['result'] == 'PASS' and len(n['passed']) == len(set(n['passed'])) == spec['proof']['native'], 'NATIVE_PASS_REQUIRED')
        required = {k + '.' + name for k, names in n['required'].items() for name in names}
        require(required <= set(n['passed']), 'NATIVE_REQUIRED_CASE_MISSING')
        http = read('http/REQUESTS.json')
        require(len(http) == spec['proof']['http'] and all(x['result'] == 'PASS' and x['status'] == x['expected'] for x in http), 'HTTP_PASS_REQUIRED')
        require(len(read('http/NATIVE_DATABASE_COMPARISONS.json')) == spec['proof']['swift_postgresql'], 'SWIFT_POSTGRESQL_PROOF_CHANGED')
        require(read('ledger/31RPG_PROGRESS.json') == spec['ledger'], 'ACCEPTED_PROGRESS_CHANGED')
        require(read('source/VERIFICATION_after.json') == {'result': 'PASS', 'files': len(spec['source_hashes']), 'mismatches': []}, 'SOURCE_PROOF_CHANGED')
    return {'result': 'PASS', 'archive_sha256': spec['proof']['archive_sha256'], 'manifest_entries': len(manifest)}


def content_check(rel, raw):
    p = PurePosixPath(rel)
    forbidden = {'.env', '.env.staging', '.env.production', '.DS_Store', 'credentials.json'}
    require(not any(x in forbidden or x in ('build', 'DerivedData', 'xcuserdata', 'node_modules') or
                    x.startswith('.env.') for x in p.parts) and
            not any(x.lower() in ('backup', 'backups') or (x.startswith('.') and 'backup' in x.lower())
                    for x in p.parts[:-1]), 'NON_SOURCE_PATH_REJECTED:' + rel)
    require(p.suffix.lower() not in ('.zip', '.p12', '.pfx', '.key', '.keystore', '.xcuserstate'), 'PRIVATE_OR_GENERATED_PATH_REJECTED:' + rel)
    require(not re.search(rb'-----BEGIN (?:RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----|\bgh[pousr]_[A-Za-z0-9]{36,}\b|\bAKIA[0-9A-Z]{16}\b', raw), 'SECRET_MATERIAL_REJECTED:' + rel)


def checkpoint_docs(spec, repo, context):
    proof = spec['proof']
    # Historical acceptance snapshots are left intact; this is the current projection.
    current = dict(schema_version=1, programme=spec['programme'], checkpoint=spec['checkpoint'], repository=repo,
                   cause=spec['cause'], accepted=spec['ledger']['accepted'],
                   completed=spec['ledger']['completed'], total=spec['ledger']['total'],
                   programme_status=spec['ledger']['programme_status'], close_allowed=spec['ledger']['close_allowed'],
                   D=spec['ledger']['D'], remaining_d=proof['summary']['remaining_d'],
                   verified_at=spec['recorded_at'], evidence_archive=proof['archive_name'],
                   evidence_sha256=proof['archive_sha256'],
                   git_record='This record belongs to its containing Git commit. Cross-repository commit IDs are in the checkpoint evidence and local executor state.',
                   commit_policy='one-local-commit-per-changed-repository-after-verified-pass',
                   validation={'server_jvm': proof['jvm'], 'admin_native': proof['native'],
                               'http': proof['http'], 'swift_postgresql': proof['swift_postgresql']},
                   active_context_captured_without_prior_content_hash=context)
    policy = dict(schema_version=1, enabled=True, repositories=['server', 'business', 'admin'],
                  trigger='completed verified PASS, including WARN whose validated sub-block explicitly passed',
                  exclude_failed_or_pending_validation=True, commits='separate-local-repositories',
                  skip_empty_commits=True, push=False, amend=False,
                  approved_on='2026-11-01', source='Explicit user request in this conversation',
                  precedence='User instruction supersedes prior deferral of progress commits until G12/K. This does not accept D or close the programme.',
                  integration='Future executors call the checkpoint helper after their successful evidence and source checks. Merely printing PASS is insufficient.',
                  logs='docs/progress/31RPG_CURRENT.json, docs/progress/checkpoints/<checkpoint>.json, Git checkpoint state and executor evidence',
                  recovery='Resume completed repositories; never rewrite an existing commit; preserve unrelated staged changes.')
    note = ('# Registro automático de avances\n\n'
            'Autorizado por el usuario el 1 de noviembre de 2026. Cada ejecutor nuevo debe incorporar '
            'el registro al finalizar un PASS verificado y crear commits locales separados en Server, Business y Admin. '
            'Los repositorios sin cambios no necesitan un commit vacío.\n\n'
            'El estado actual está en `31RPG_CURRENT.json`; los registros de cada hito están en `checkpoints/`. '
            'Un PASS de un bloque no equivale a la aceptación de todo D. Los registros históricos de aceptación se conservan.\n\n'
            'Los commits contienen fuentes, pruebas, configuración activa y registros de avance del alcance aprobado. '
            'El índice de archivos ajenos a ese alcance se conserva. Los identificadores de los tres commits quedan en '
            'la evidencia del ejecutor y en su estado local.\n\n'
            'Integración: el siguiente ejecutor debe producir su manifiesto de fuentes, validar su evidencia y llamar '
            '`CheckpointSet.prepare()` y `CheckpointSet.commit_all()` antes de anunciar el registro de commits. '
            'Debe adaptar `verify_proof` a sus comprobaciones concretas y usar los HEAD del último registro como base. '
            'Este mecanismo no observa ni ejecuta scripts antiguos por sí solo.\n')
    if 'jvm_fresh' in proof:
        current['validation'].update(server_jvm_fresh=proof['jvm_fresh'],
                                     server_jvm_reused=proof['jvm_reused'],
                                     server_jvm_execution=proof['jvm_execution'])
    if 'native_fresh' in proof:
        current['validation'].update(admin_native_fresh=proof['native_fresh'],
                                     admin_native_reused=proof['native_reused'])
    if 'E' in spec['ledger']:
        current['E'] = spec['ledger']['E']
        current['remaining_e'] = proof['summary']['remaining_e']
        current['next_allowed_literal'] = 'E'
        policy['precedence'] = 'Explicit user authorization: local commits record each verified sub-block; acceptance and programme closure are separate gates.'
        note = note.replace('todo D', 'todo el literal activo')
    extra = {}
    if spec.get('git_publication'):
        publication_policy = spec['git_publication']
        current['commit_policy'] = 'Commit each validated change as José Ruiz and verify it on the configured remote branch.'
        current['git_publication'] = publication_policy
        policy.update(push=True,author=publication.AUTHOR,committer=publication.AUTHOR,approved_on='2026-12-02',
                      commits='separate-repositories',precedence='Explicit author and push instructions from José Ruiz.',
                      integration='Release executors commit each repository, then verify its checkpoint on origin.',
                      recovery='Resume missing pushes with the same verified commit IDs.')
        note = ('# Automatic progress commits and pushes\n\n'
                'For each verified pass, record the scoped changes separately in Server, Business iOS and Admin iOS. '
                'Use José Ruiz for the author and committer. Use the repository email configured for José Ruiz.\n\n'
                'CheckpointSet.prepare() prepares all local commits. CheckpointSet.commit_all() commits and publishes them. '
                'A runner with a persistent journal can request local commits first and call publish_verified() after checking their receipts. '
                'Verify each commit on its named origin branch before announcing completion. '
                'The evidence records the branch, checkpoint commit and observed remote head. Resume partially completed pushes using the same IDs.\n')
        helper = Path(__file__).with_name('nexo_publish_checkpoint.py').read_bytes()
        require(sha(helper)==publication_policy['publisher_sha256'],'PUBLICATION_HELPER_CHANGED')
        extra['scripts/nexo_publish_checkpoint.py'] = helper
    return {**extra,'docs/progress/31RPG_CURRENT.json': encode(current),
            'docs/progress/checkpoints/' + spec['checkpoint'] + '.json': encode(current),
            'docs/progress/AUTOMATIC_COMMITS.json': encode(policy),
            'docs/progress/README.md': note.encode()}


class CheckpointSet:
    """Call only after verify_proof; prepare validates all repositories before commits."""
    def __init__(self, roots, spec, out, helper):
        self.roots = {k: Path(v).resolve() for k, v in roots.items()}
        self.spec, self.out, self.helper = spec, Path(out), bytes(helper)
        self.stack = contextlib.ExitStack()
        self.plans, self.results = {}, {}

    def close(self):
        self.stack.close()

    def write(self, rel, value):
        atomic(self.out / rel, encode(value))

    def prepare(self):
        require(set(self.roots) == {'server', 'business', 'admin'} and len(set(self.roots.values())) == 3,
                'THREE_SEPARATE_REPOSITORIES_REQUIRED')
        for label in ['server', 'business', 'admin']:
            self.plans[label] = self.prepare_repo(label)
        for label, plan in self.plans.items():
            for rel in plan['paths']:
                raw = plan['docs'].get(rel)
                if raw is None:
                    raw = regular(plan['root'], rel).read_bytes()
                previous = git(plan['root'], 'show', plan['before'] + ':' + rel, raw=True, accepted=(0, 128))
                if previous != raw:
                    content_check(rel, raw)
        common = [p['common'] for p in self.plans.values()]
        require(len(set(common)) == 3, 'REPOSITORIES_SHARE_GIT_STORAGE')
        self.write('git/PLAN.json', {k: {f: p[f] for f in ['before', 'branch', 'source_hashes', 'context_hashes', 'paths', 'already_committed', 'outside_paths']} for k, p in self.plans.items()})
        return self.plans

    def prepare_repo(self, label):
        root = self.roots[label]
        require(root.is_dir() and Path(git(root, 'rev-parse', '--show-toplevel')).resolve() == root, 'REPOSITORY_ROOT_MISMATCH:' + label)
        common = Path(git(root, 'rev-parse', '--git-common-dir'))
        common = (root / common).resolve() if not common.is_absolute() else common.resolve()
        gd = Path(git(root, 'rev-parse', '--absolute-git-dir'))
        require(not any((gd / p).exists() for p in ['MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'rebase-merge', 'rebase-apply', 'sequencer']), 'GIT_OPERATION_IN_PROGRESS:' + label)
        require(not git(root, 'ls-files', '--unmerged'), 'UNRESOLVED_GIT_CONFLICT:' + label)
        branch = git(root, 'symbolic-ref', '--quiet', 'HEAD')
        expected = self.spec['identities'][label]
        require(branch == 'refs/heads/' + expected['branch'], 'REPOSITORY_BRANCH_CHANGED:' + label)
        remotes = {r['name']: normalized_remote(r['url']) for r in expected['remotes']}
        require(remotes and all(normalized_remote(git(root, 'remote', 'get-url', name)) == value for name, value in remotes.items()), 'REPOSITORY_REMOTE_MISMATCH:' + label)
        publication.identity(root)
        git(root, 'var', 'GIT_AUTHOR_IDENT')
        git(root, 'var', 'GIT_COMMITTER_IDENT')
        require(not git(root, 'config', '--get', 'core.sparseCheckout', accepted=(0, 1)).lower() == 'true', 'SPARSE_CHECKOUT_REVIEW_REQUIRED:' + label)
        before = git(root, 'rev-parse', 'HEAD')
        hashes = {k.split('/', 1)[1]: v for k, v in self.spec['source_hashes'].items() if k.startswith(label + '/')}
        require(hashes, 'SOURCE_MANIFEST_EMPTY:' + label)
        for rel, digest in hashes.items():
            raw = regular(root, rel).read_bytes()
            require(sha(raw) == digest, 'SOURCE_CHANGED_SINCE_PASS:' + label + '/' + rel)
        context = {}
        for rel in self.spec.get('context_paths', {}).get(label, []):
            raw = regular(root, rel).read_bytes()
            content_check(rel, raw)
            context[rel] = sha(raw)
        docs = checkpoint_docs(self.spec, label, context)
        docs['scripts/nexo_pass_checkpoint.py'] = self.helper
        record_path = 'docs/progress/checkpoints/' + self.spec['checkpoint'] + '.json'
        committed = git(root, 'show', 'HEAD:' + record_path, raw=True, accepted=(0, 128))
        already = bool(committed) and committed == docs[record_path]
        state_path = common / 'nexo-pass-checkpoints' / (self.spec['checkpoint'] + '.json')
        require(before == expected['commit'] or already, 'REPOSITORY_HEAD_CHANGED:' + label)
        if already:
            require(state_path.is_file() and not state_path.is_symlink(), 'CHECKPOINT_COMMIT_RECEIPT_REQUIRED:' + label)
            recorded = load(state_path)
            require(recorded.get('expected_tree') == git(root, 'rev-parse', 'HEAD^{tree}') and
                    recorded.get('checkpoint_parent') == expected['commit'] and
                    git(root, 'rev-parse', 'HEAD^') == expected['commit'], 'CHECKPOINT_COMMIT_RECEIPT_CHANGED:' + label)
            for rel, raw in docs.items():
                require(git(root, 'show', 'HEAD:' + rel, raw=True, accepted=(0, 128)) == raw, 'COMMITTED_PROGRESS_CHANGED:' + label)
        else:
            require(not committed, 'CHECKPOINT_ID_ALREADY_USED:' + label)
        doc_before = {}
        for rel, raw in docs.items():
            target = root / rel
            require(root in target.resolve().parents and not target.is_symlink(), 'PROGRESS_PATH_INVALID')
            previous = regular(root, rel).read_bytes() if target.exists() else None
            if previous is not None and previous != raw:
                require(rel != record_path and git(root, 'show', 'HEAD:' + rel, raw=True, accepted=(0, 128)) == previous,
                        'PROGRESS_FILE_HAS_UNCOMMITTED_CONTENT:' + rel)
            doc_before[rel] = previous
        # Reserve the real index. Build the commit with a private index, leaving other staged work intact.
        index = gd / 'index'
        lock = gd / 'index.lock'
        try:
            fd = os.open(lock, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            raise CheckpointError('GIT_INDEX_BUSY:' + label) from None
        os.close(fd)
        lock_stat = lock.stat()
        def release_lock():
            if lock.exists():
                current = lock.stat()
                if (current.st_dev, current.st_ino) == (lock_stat.st_dev, lock_stat.st_ino):
                    lock.unlink()
        self.stack.callback(release_lock)
        original_index = index.read_bytes() if index.exists() else None
        paths = sorted(set(hashes) | set(context) | set(docs))
        for rel in paths:
            safe_relative(rel)
        dirty = git(root, 'status', '--porcelain=v1', '-z', '--untracked-files=all', raw=True)
        # Store filenames only, never source contents or credentials, for excluded unrelated work.
        fields = dirty.split(b'\0'); outside = []; i = 0
        while i < len(fields) and fields[i]:
            row = fields[i].decode('utf-8'); rel = row[3:]; code = row[:2]
            if rel not in paths:
                outside.append(rel)
            i += 2 if 'R' in code or 'C' in code else 1
        return dict(root=root, common=common, gd=gd, index=index, lock=lock, original_index=original_index,
                    before=before, branch=branch, source_hashes=hashes, context_hashes=context, docs=docs, doc_before=doc_before,
                    paths=paths, already_committed=already, state_path=state_path, outside_paths=outside)

    def assert_unchanged(self, p):
        root = p['root']
        require(git(root, 'rev-parse', 'HEAD') == p['before'] and git(root, 'symbolic-ref', 'HEAD') == p['branch'], 'CONCURRENT_HEAD_CHANGE:' + root.name)
        require((p['index'].read_bytes() if p['index'].exists() else None) == p['original_index'], 'CONCURRENT_INDEX_CHANGE:' + root.name)
        for rel, digest in {**p['source_hashes'], **p['context_hashes']}.items():
            require(sha(regular(root, rel).read_bytes()) == digest, 'CONCURRENT_SOURCE_CHANGE:' + rel)

    def sync_index(self, p, commit, work):
        root = p['root']; idx = work / 'sync-index'
        if p['original_index'] is None:
            git(root, 'read-tree', p['before'], index=idx)
        else:
            idx.write_bytes(p['original_index'])
        # Only included paths are synchronized; unrelated partial staging stays byte-for-byte in its blobs.
        for offset in range(0, len(p['paths']), 100):
            git(root, 'reset', '-q', commit, '--', *p['paths'][offset:offset + 100], index=idx)
        require((p['index'].read_bytes() if p['index'].exists() else None) == p['original_index'], 'CONCURRENT_INDEX_CHANGE_BEFORE_SYNC')
        with p['lock'].open('wb') as stream:
            stream.write(idx.read_bytes()); stream.flush(); os.fsync(stream.fileno())
        os.replace(p['lock'], p['index'])

    def commit_repo(self, label):
        p = self.plans[label]; root = p['root']
        self.assert_unchanged(p)
        for rel, raw in p['docs'].items():
            target = root / rel
            require(root in target.resolve().parents and not target.is_symlink(), 'PROGRESS_PATH_INVALID')
            require((target.read_bytes() if target.is_file() else None) == p['doc_before'][rel], 'PROGRESS_CHANGED_DURING_PREPARATION:' + rel)
            if p['doc_before'][rel] != raw:
                atomic(target, raw, mode=0o644)
        hashes = {**p['source_hashes'], **p['context_hashes'], **{k: sha(v) for k, v in p['docs'].items()}}
        with tempfile.TemporaryDirectory(prefix='nexo-pass-git-', dir=p['gd']) as name:
            work = Path(name); idx = work / 'commit-index'
            git(root, 'read-tree', p['before'], index=idx)
            for offset in range(0, len(p['paths']), 100):
                git(root, 'add', '--', *p['paths'][offset:offset + 100], index=idx)
            tree = git(root, 'write-tree', index=idx)
            # Ensure clean filters, hooks, attributes or missing files cannot silently change the accepted bytes.
            for rel, digest in hashes.items():
                require(sha(git(root, 'show', ':' + rel, raw=True, index=idx)) == digest, 'GIT_INDEX_CONTENT_DIFFERS:' + rel)
            changed = git(root, 'diff', '--cached', '--name-only', '-z', p['before'], index=idx, raw=True)
            changed = [x.decode() for x in changed.split(b'\0') if x]
            require(set(changed) <= set(p['paths']), 'UNRELATED_CHANGE_ENTERED_COMMIT')
            for rel in changed:
                content_check(rel, regular(root, rel).read_bytes())
            self.assert_unchanged(p)
            if not changed:
                commit = p['before']; result = 'REUSED' if p['already_committed'] else 'UNCHANGED'
            else:
                require(not p['already_committed'], 'CHECKPOINT_ALREADY_COMMITTED_WITH_NEW_CHANGES')
                message = (f'chore(progress): record {self.spec["checkpoint"]} PASS in {label}\n\n'
                           + self.spec['scope'] + '\n\n'
                           + 'Validation: ' + self.spec['cause'] + '\n'
                           + 'Nexo-Checkpoint: ' + self.spec['checkpoint'] + '\n'
                           + 'Nexo-Evidence-SHA256: ' + self.spec['proof']['archive_sha256'] + '\n')
                msg = work / 'message.txt'; msg.write_text(message)
                atomic(p['state_path'], encode(dict(status='PREPARED', repository=label, checkpoint=self.spec['checkpoint'],
                                                   checkpoint_parent=p['before'], expected_tree=tree)))
                # Normal git commit honors the configured identity, hooks and signing settings.
                git(root, '-c', 'author.name='+publication.AUTHOR, '-c', 'committer.name='+publication.AUTHOR, 'commit', '-F', str(msg), index=idx)
                commit = git(root, 'rev-parse', 'HEAD')
                preliminary = dict(status='COMMITTED_INDEX_SYNC_PENDING', repository=label, before=p['before'], after=commit,
                                   tree=git(root, 'rev-parse', 'HEAD^{tree}'), expected_tree=tree, checkpoint_parent=p['before'],
                                   branch=p['branch'], checkpoint=self.spec['checkpoint'])
                atomic(p['state_path'], encode(preliminary))
                self.results[label] = preliminary; self.write('git/COMMITS.json', self.results)
                require(git(root, 'rev-parse', 'HEAD^') == p['before'] and git(root, 'rev-parse', 'HEAD^{tree}') == tree and
                        git(root, 'symbolic-ref', 'HEAD') == p['branch'], 'COMMIT_CONTENT_CHANGED_BY_HOOK_OR_CONCURRENCY')
                result = 'COMMITTED'
            self.sync_index(p, commit, work)
        for rel, digest in hashes.items():
            require(sha(regular(root, rel).read_bytes()) == digest, 'WORKTREE_CHANGED_DURING_COMMIT:' + rel)
        record = dict(status=result, repository=label, checkpoint=self.spec['checkpoint'], before=p['before'], after=commit,
                      checkpoint_parent=self.spec['identities'][label]['commit'], expected_tree=tree,
                      tree=git(root, 'rev-parse', 'HEAD^{tree}'), branch=p['branch'], files_committed=len(changed),
                      excluded_paths=p['outside_paths'], evidence_sha256=self.spec['proof']['archive_sha256'],
                      source_hashes=hashes, unrelated_staging_preserved=True, pushed=False)
        atomic(p['state_path'], encode(record)); self.results[label] = record
        self.write('git/COMMITS.json', self.results)
        return record

    def commit_all(self, defer_publication=False):
        require(set(self.plans) == {'server', 'business', 'admin'}, 'ALL_REPOSITORIES_MUST_BE_PREPARED')
        try:
            for label in ['server', 'business', 'admin']:
                self.commit_repo(label)
            if not defer_publication:
                publish_verified(self.roots,self.results,self.spec['checkpoint'],lambda rows:self.write('git/PUSHES.json',rows))
            return self.results
        finally:
            self.close()

def publish_verified(roots, records, checkpoint, save):
    receipts=publication.publish(roots,records,checkpoint,save)
    for label,root in roots.items():
        common=Path(git(root,'rev-parse','--git-common-dir'))
        path=root/common/'nexo-pass-checkpoints'/(checkpoint+'.json')
        entry=load(path)
        require(entry['after']==receipts[label]['checkpoint_commit'],'PUBLISHED_RECEIPT_DIFFERS:'+label)
        entry.update(pushed=True,publication=receipts[label])
        atomic(path,encode(entry))
        records[label]=entry
    return receipts
