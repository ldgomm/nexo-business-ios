"""Publish an evidenced checkpoint to each repository's existing GitHub branch."""
import json
import os
from pathlib import Path
import re
import subprocess
import unicodedata

AUTHOR = 'José Ruiz'
# This is the authenticated repository owner's public GitHub no-reply address.
NOREPLY = '193429869+ldgomm@users.noreply.github.com'
REPOS = {'server':'nexo-server', 'business':'nexo-business-ios', 'admin':'nexo-admin-ios'}
OID = re.compile(r'[0-9a-f]{40}')
BOT = re.compile(r'codex',re.I)


class PublicationError(RuntimeError):
    pass


def check(condition, message):
    if not condition:
        raise PublicationError(message)


def command(root, args, accepted=(0,), network=False):
    env = {name:value for name,value in os.environ.items() if not name.startswith('GIT_')}
    env['GIT_NO_REPLACE_OBJECTS'] = '1'
    env['LC_ALL'] = 'C'
    try:
        result = subprocess.run(['git','-C',str(root),*args],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE,
                                timeout=300 if network else 60)
    except subprocess.TimeoutExpired:
        raise PublicationError('GIT_CONNECTION_TIMED_OUT:'+root.name+'; rerun the same script to verify the remote.') from None
    if result.returncode not in accepted:
        error = result.stderr.decode(errors='replace').lower()
        if any(s in error for s in ('permission denied','authentication failed','could not read username',
                                    'repository not found','write access','403','publickey')):
            reason = 'GIT_REMOTE_ACCESS_REQUIRED'
        elif any(s in error for s in ('protected branch','protected branch hook','repository rule','gh013','gh006','pre-receive hook declined')):
            reason = 'GIT_REMOTE_BRANCH_RULE'
        elif any(s in error for s in ('non-fast-forward','fetch first','stale info')):
            reason = 'GIT_REMOTE_MOVED'
        else:
            reason = 'GIT_REMOTE_UNAVAILABLE' if network else 'GIT_CHECKPOINT_OBJECT_UNAVAILABLE'
        raise PublicationError(reason+':'+root.name+' ('+next((a for a in args if a in ('fetch','push','ls-remote','log','show','cat-file')),'git')+')')
    return result


def value(root,*args,network=False):
    return command(root,list(args),network=network).stdout.decode('utf-8').strip()


def ancestry(root,ancestor,descendant):
    return command(root,['merge-base','--is-ancestor',ancestor,descendant],accepted=(0,1)).returncode==0


def identity(root):
    email = command(root,['config','--get','user.email'],accepted=(0,1)).stdout.decode().strip()
    if not re.fullmatch(r'[^\s<>@]+@[^\s<>@]+',email) or BOT.search(email):
        email = NOREPLY
    # Restrict settings to these checkouts. author.* and committer.* can override user.*.
    for key,setting in [('user.name',AUTHOR),('user.email',email),('author.name',AUTHOR),('author.email',email),
                        ('committer.name',AUTHOR),('committer.email',email)]:
        value(root,'config','--local','--replace-all',key,setting)
    for key in ('GIT_AUTHOR_IDENT','GIT_COMMITTER_IDENT'):
        check(value(root,'var',key).startswith(AUTHOR+' <'+email+'> '),'GIT_IDENTITY_OVERRIDE:'+root.name)
    return email


def inspect_authorship(root,sha,tip=False,require_committer=True):
    raw=value(root,'show','-s','--no-show-signature','--format=%an%x00%ae%x00%cn%x00%ce%x00%B',sha)
    author,email,committer,commit_mail,message=raw.split('\0',4)
    names=[unicodedata.normalize('NFC',s) for s in (author,committer)]
    trailers=re.findall(r'^Co-authored-by:\s*(.*)$',message,re.I|re.M)
    check(not any(BOT.search(v) for v in [*names,email,commit_mail,*trailers]),
          'GIT_CODEX_ATTRIBUTION_FOUND:'+root.name+' '+sha[:12])
    if tip:
        check(names[0]==AUTHOR and (not require_committer or names[1]==AUTHOR),'GIT_EXISTING_AUTHOR_DIFFERS:'+root.name+' '+sha[:12]+
              ' (changing an existing author would change the verified commit ID)')
    return names


def validate_origin(root,repo):
    allowed={f'https://github.com/ldgomm/{repo}',f'git@github.com:ldgomm/{repo}',
             f'ssh://git@github.com/ldgomm/{repo}'}
    for flags in ([],['--push']):
        urls=value(root,'remote','get-url',*flags,'--all','origin').splitlines()
        check(len(urls)==1 and urls[0].removesuffix('.git') in allowed,'GIT_DESTINATION_DIFFERS:'+repo)
    return value(root,'remote','get-url','--push','origin')


def remote_tip(root,url,ref):
    result=value(root,'ls-remote','--refs',url,ref,network=True)
    if not result:
        return None
    fields=result.split()
    check(len(fields)==2 and OID.fullmatch(fields[0]) and fields[1]==ref,'GIT_REMOTE_REF_INVALID:'+root.name)
    return fields[0]


def get_object(root,url,ref,sha):
    if command(root,['cat-file','-e',sha+'^{commit}'],accepted=(0,1,128)).returncode:
        value(root,'fetch','--no-tags','--no-write-fetch-head','--recurse-submodules=no','--refmap=',url,ref,network=True)
    check(command(root,['cat-file','-e',sha+'^{commit}'],accepted=(0,1,128)).returncode==0,
          'GIT_REMOTE_MOVED:'+root.name)


def outgoing_authors(root,sha,base):
    args=['log','--no-show-signature','--format=%H%x00%an%x00%ae%x00%cn%x00%ce%x00%(trailers:key=Co-authored-by,valueonly)%x00',
          sha if base is None else base+'..'+sha]
    # Raw identities keep an email alias or mailmap from disguising an automation author.
    for line in value(root,*args).split('\0\n'):
        if not line:continue
        columns=line.rstrip('\0').split('\0')
        check(len(columns)>=5 and OID.fullmatch(columns[0]),'GIT_OUTGOING_IDENTITIES_INVALID:'+root.name)
        check(not any(BOT.search(v) for v in columns[1:]),'GIT_CODEX_ATTRIBUTION_FOUND:'+root.name+' '+columns[0][:12])


def publish(roots,records,checkpoint,save,origin=validate_origin):
    plans={}
    receipts={}
    for label,name in REPOS.items():
        root=roots[label];record=records[label];sha=record['after'];ref=record['branch']
        check(OID.fullmatch(sha) and ref.startswith('refs/heads/') and ref==value(root,'symbolic-ref','HEAD'),
              'GIT_CHECKPOINT_BRANCH_DIFFERS:'+name)
        check(ancestry(root,sha,'HEAD'),'GIT_VERIFIED_COMMIT_NOT_ON_BRANCH:'+name)
        names=inspect_authorship(root,sha,tip=True,require_committer=checkpoint!='E372')
        url=origin(root,name);head=remote_tip(root,url,ref)
        if head:
            get_object(root,url,ref,head)
        present=bool(head and ancestry(root,sha,head))
        if not present:
            check(head is None or ancestry(root,head,sha),'GIT_REMOTE_DIVERGED:'+name+' '+ref)
            outgoing_authors(root,sha,head)
        plans[label]=(url,sha,ref,present,names)
    for label,(url,sha,ref,present,names) in plans.items():
        root=roots[label]
        if not present:
            # Explicit object and destination. A local branch can advance while the other repos are being pushed.
            value(root,'-c','push.followTags=false','push','--porcelain','--no-follow-tags','--recurse-submodules=no',
                  url,sha+':'+ref,network=True)
        tip=remote_tip(root,url,ref)
        check(tip is not None,'GIT_REMOTE_REF_MISSING:'+root.name)
        get_object(root,url,ref,tip)
        check(ancestry(root,sha,tip),'GIT_REMOTE_VERIFICATION_FAILED:'+root.name)
        receipts[label]={'repository':label,'checkpoint':checkpoint,'branch':ref,'checkpoint_commit':sha,'remote_head':tip,
                         'author':names[0],'committer':names[1],'published':True,
                         'action':'ALREADY_PRESENT' if present else 'PUSHED','remote_contains_checkpoint':True}
        save(dict(receipts))
    return receipts
