#!/usr/bin/env node
// Explicit per-package approval on the main checkout. Installs only on linked checkouts.
'use strict'
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const crypto = require('node:crypto')
const {execFileSync} = require('node:child_process')
const stat = p => fs.lstatSync(p,{throwIfNoEntry:false,bigint:true})
const exists = p => !!stat(p)
const read = p => fs.readFileSync(p,'utf8')
const digest = data => crypto.createHash('sha256').update(JSON.stringify(data)).digest('hex')
const skip = reason => console.log(reason + '. Left untouched')
const home = fs.realpathSync(os.homedir())
const trust = path.join(home,'Library','Application Support','DevCommand','InstallTrust')
const cache = path.join(home,'Library','Caches','DevCommand','npm')
const bundled = path.resolve(__dirname,'../MacOS/DevCommand')
const binary = exists(bundled) ? bundled : process.env.DEVCOMMAND_BINARY

// Neither consent nor cache receipts may be redirected through links or edited by other users.
function privateDirectory(dir) {
    const parent = path.dirname(dir)
    if (parent !== home) privateDirectory(parent)
    if (!exists(dir)) fs.mkdirSync(dir,{mode:0o700})
    const info = stat(dir)
    if (!info.isDirectory() || info.uid !== BigInt(process.getuid()) || (info.mode & 0o022n))
        throw Error('Unsafe settings or cache directory')
}
function record(file,value) {
    privateDirectory(path.dirname(file))
    const temp = file + '.' + crypto.randomUUID()
    fs.writeFileSync(temp,value,{flag:'wx',mode:0o600})
    fs.renameSync(temp,file)
}
function receipt(file) {
    if (!exists(file)) return null
    privateDirectory(path.dirname(file))
    const info = stat(file)
    return info.isFile() && info.uid === BigInt(process.getuid()) && !(info.mode & 0o077n) ? read(file) : null
}

// Resolve both sides of the worktree registration without executing Git in an unknown repo.
function project(cwd) {
    let root = fs.realpathSync(cwd)
    while (!exists(path.join(root,'.git'))) {
        if (root === path.dirname(root)) return null
        root = path.dirname(root)
    }
    const dot = path.join(root,'.git')
    const linked = stat(dot).isFile()
    let common = dot
    if (linked) {
        const match = /^gitdir: (.+)$/.exec(read(dot).trim())
        if (!match) return null
        const meta = fs.realpathSync(path.resolve(root,match[1]))
        const back = path.join(meta,'gitdir')
        if (!stat(back)?.isFile() || fs.realpathSync(path.resolve(meta,read(back).trim())) !== dot ||
            path.basename(path.dirname(meta)) !== 'worktrees') return null
        common = path.dirname(path.dirname(meta))
        const commonFile = path.join(meta,'commondir')
        if (!stat(commonFile)?.isFile() || fs.realpathSync(path.resolve(meta,read(commonFile).trim())) !== common)
            return null
    }
    const info = stat(common)
    if (!info?.isDirectory() || path.basename(common) !== '.git') return null
    const sub = path.relative(root,fs.realpathSync(cwd))
    return {linked,root,common,sub,id:digest([common,String(info.dev),String(info.ino),sub])}
}

function inputs(dir,root) {
    for (let p=dir; p!==root;) {
        p = path.dirname(p)
        const manifest = path.join(p,'package.json')
        if (exists(path.join(p,'.npmrc')) || exists(path.join(p,'pnpm-workspace.yaml')) ||
            (exists(manifest) && (!stat(manifest).isFile() || JSON.parse(read(manifest)).workspaces))) return null
    }
    const names = ['package.json','package-lock.json']
    if (names.some(name=>!stat(path.join(dir,name))?.isFile()) ||
        ['binding.gyp','patches','.npmrc','npm-shrinkwrap.json','pnpm-lock.yaml','yarn.lock','bun.lock','bun.lockb',
         '.npm-extension.cjs','.npm-extension.mjs'].some(name=>exists(path.join(dir,name)))) return null
    const [pkg,lock] = names.map(name=>JSON.parse(read(path.join(dir,name))))
    const lifecycle = ['preinstall','install','postinstall','prepublish','preprepare','prepare','postprepare','dependencies']
    if (pkg.workspaces || pkg.gypfile || (pkg.packageManager && !pkg.packageManager.startsWith('npm@')) ||
        lifecycle.some(name=>pkg.scripts?.[name]) || ![2,3].includes(lock.lockfileVersion) || !lock.packages?.['']) return null
    for (const [name,p] of Object.entries(lock.packages)) {
        if (!name) continue
        if (!name.startsWith('node_modules/') || name.split('/').includes('..') || p.link || p.hasInstallScript ||
            !/^sha(256|384|512)-[A-Za-z0-9+/]+=*$/.test(p.integrity) || !/^https:\/\//.test(p.resolved)) return null
    }
    return {pkg,lock,hash:digest([pkg,lock])}
}

// Digest the isolated clone, including executable bits and link destinations. A cache
// filename identifies inputs but cannot attest that the actual package bytes survived.
function seal(root) {
    const hash = crypto.createHash('sha256')
    function walk(dir) {
        for (const name of fs.readdirSync(dir).sort()) {
            const file = path.join(dir,name)
            const info = stat(file)
            hash.update(JSON.stringify([path.relative(root,file),String(info.mode)]))
            if (info.isDirectory()) walk(file)
            else if (info.isFile() && !name.endsWith('.node')) {
                hash.update(String(info.size) + ':')
                hash.update(fs.readFileSync(file))
            } else if (info.isSymbolicLink()) {
                const target = fs.readlinkSync(file)
                if (path.isAbsolute(target) || !fs.realpathSync(file).startsWith(root + path.sep))
                    throw Error('External package link')
                hash.update(JSON.stringify(target))
            } else throw Error('Non-portable install')
        }
    }
    walk(root)
    return hash.digest('hex')
}
function clone(src,dst) {
    if (!binary) throw Error('Missing DevCommand binary')
    execFileSync(binary,['--clone-install',src,dst],{stdio:'ignore'})
}

function install(dir,repo,approval,input,stage) {
    // npm never runs inside the checkout. Only approved manifests enter this empty folder.
    fs.writeFileSync(path.join(stage,'package.json'),JSON.stringify(input.pkg))
    fs.writeFileSync(path.join(stage,'package-lock.json'),JSON.stringify(input.lock))
    const npm = args=>execFileSync('npm',args,{cwd:stage,encoding:'utf8',maxBuffer:4*1024*1024})
    const config = Object.entries(process.env).filter(([k])=>/^npm_config_|^NODE_ENV$|^NODE_OPTIONS$|^ARCHFLAGS$/i.test(k)).sort()
    const key = digest(['v2',repo.id,input.hash,process.version,process.versions.modules,process.arch,
        process.platform,os.release(),npm(['--version']),npm(['config','list','--json']),config])
    const seed = path.join(cache,key)
    const proof = path.join(trust,key + '.sha256')
    const copy = path.join(stage,'verified')
    const fresh = path.join(stage,'node_modules')
    const output = path.join(dir,'node_modules')
    privateDirectory(cache)
    let source
    if (stat(seed)?.isDirectory() && receipt(proof)) {
        try {
            clone(seed,copy)
            if (seal(copy) === receipt(proof)) source = copy
        } catch { /* Unavailable or damaged cache: use an independent install. */ }
    }
    if (!source) {
        npm(['ci','--prefix',stage,'--global=false','--ignore-scripts','--no-audit','--no-fund'])
        if (!stat(fresh)?.isDirectory()) return skip('No dependencies')
        source = fresh
        if (!exists(seed)) {
            try {
                const fingerprint = seal(fresh)
                clone(fresh,seed)
                record(proof,fingerprint)
            } catch { /* A successful install need not be cacheable. */ }
        }
    }
    const current = project(dir)
    if (exists(output) || !current?.linked || current.id !== repo.id || current.root !== repo.root ||
        receipt(approval) !== input.hash || inputs(dir,repo.root)?.hash !== input.hash)
        return skip('Checkout, approval or install changed')
    // clonefile refuses any existing destination, including a symlink.
    clone(source,output)
    console.log(source === copy ? 'DevCommand cloned a verified isolated install' :
        'DevCommand installed dependencies with npm ci (scripts disabled)')
}

function setup() {
    const action = process.argv[2]
    let dir = process.cwd()
    if (action === '--claude-session') {
        const event = JSON.parse(fs.readFileSync(0,'utf8'))
        if (event.hook_event_name !== 'SessionStart' || event.source !== 'startup' ||
            typeof event.cwd !== 'string' || !path.isAbsolute(event.cwd)) return
        dir = fs.realpathSync(event.cwd)
    }
    const repo = project(dir)
    if (!repo || process.argv.length > 3) return skip('Unknown project or command')
    const approval = path.join(trust,repo.id + '.approved')
    if (action === '--revoke') {
        if (repo.linked) return skip('Revoke from main checkout')
        record(approval,'revoked')
        return console.log('Setup approval revoked')
    }
    if (action !== '--trust') {
        if (!repo.linked || (action && action !== '--claude-session')) return skip('Expected a linked checkout')
        if (exists(path.join(dir,'node_modules'))) return skip('Existing install')
        if (action === '--claude-session' && (!process.env.CLAUDE_PROJECT_DIR ||
            project(process.env.CLAUDE_PROJECT_DIR)?.common !== repo.common)) return skip('Session project mismatch')
    } else if (repo.linked) return skip('Approve from main checkout')
    const input = inputs(dir,repo.root)
    if (!input) return skip('Unsupported dependency inputs')
    if (action !== '--trust' && receipt(approval) !== input.hash)
        return skip('Run --trust on these inputs in the main checkout first')
    const git = (...args)=>execFileSync('/usr/bin/git',['--no-optional-locks','-c','core.fsmonitor=false',
        '-c','core.hooksPath=/dev/null','ls-files',...args],{
        cwd:dir,encoding:'utf8',env:{HOME:home,PATH:'/usr/bin:/bin',TMPDIR:os.tmpdir(),GIT_CONFIG_GLOBAL:'/dev/null'}
    })
    if (git('--','node_modules') || git('--error-unmatch','--','package.json','package-lock.json').trim().split('\n').length !== 2)
        return skip('Unexpected tracked files')
    if (action === '--trust') {
        record(approval,input.hash)
        return console.log('Setup approved for matching manifests in linked checkouts')
    }
    const stage = fs.mkdtempSync(path.join(fs.realpathSync(os.tmpdir()),'devcommand-setup-'))
    try { install(dir,repo,approval,input,stage) }
    finally { fs.rmSync(stage,{recursive:true,force:true}) }
}
try { setup() } catch {
    console.error('DevCommand setup stopped. Check project files, permissions, npm availability and APFS support.')
    process.exitCode = 1
}
