// Isolated offline test. No user projects or npm caches are used.
'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const {execFileSync: run} = require('node:child_process')
const root = fs.realpathSync(fs.mkdtempSync('/tmp/devcommand-npm-'))
const repo = path.join(root, 'main')
const env = {PATH:process.env.PATH, DEVCOMMAND_BINARY:process.env.DEVCOMMAND_BINARY || path.resolve(__dirname,'../.build/out/Products/Debug/DevCommand'),
    HOME:root, npm_config_cache:path.join(root,'cache'), npm_config_offline:'true', GIT_CONFIG_GLOBAL:'/dev/null'}
const helper = path.join(__dirname,'worktree-setup.cjs')
const output = dir => path.join(dir,'node_modules')
function git(...args) { run('git',['-c','core.hooksPath=/dev/null','-C',repo,...args],{env}) }
function setup(cwd,...args) {
    return run(process.execPath,[helper,...args],{cwd,env,encoding:'utf8'})
}
function hook(dir,project) {
    return run(process.execPath,[helper,'--claude-session'],{
        cwd:repo,env:{...env,CLAUDE_PROJECT_DIR:project},encoding:'utf8',
        input:JSON.stringify({hook_event_name:'SessionStart',source:'startup',cwd:dir})
    })
}
try {
    const pkg = path.join(root,'package')
    fs.mkdirSync(pkg)
    fs.writeFileSync(path.join(pkg,'package.json'), '{"name":"demo-fixture","version":"1.0.0"}')
    const tar = path.join(root,'fixture.tgz')
    run('/usr/bin/tar',['-czf',tar,'-C',root,'package'],{env})
    run('npm',['cache','add',tar],{cwd:root,env})
    const integrity = 'sha512-' + require('node:crypto').createHash('sha512').update(fs.readFileSync(tar)).digest('base64')
    fs.mkdirSync(repo)
    git('init','-b','main')
    const manifest = {name:'demo',version:'1.0.0',dependencies:{'demo-fixture':'1.0.0'}}
    const locked = {version:'1.0.0',integrity,resolved:'https://registry.npmjs.org/demo-fixture/-/demo-fixture-1.0.0.tgz'}
    const lock = {lockfileVersion:3,packages:{'':manifest,'node_modules/demo-fixture':locked}}
    const nested = dir => path.join(dir,'web app')
    fs.mkdirSync(nested(repo))
    for (const dir of [repo,nested(repo)]) {
        fs.writeFileSync(path.join(dir,'package.json'),JSON.stringify(manifest))
        fs.writeFileSync(path.join(dir,'package-lock.json'),JSON.stringify(lock))
    }
    git('add','.')
    git('-c','user.name=Test','-c','user.email=fixture@example.org','commit','-m','fixture')
    const [a,b,c,d,e] = ['one','two','three','four','five'].map(name=>{
        const dest = path.join(root,name)
        git('worktree','add','--detach',dest)
        return dest
    })
    fs.symlinkSync(repo,output(d))
    assert.match(setup(d),/untouched/)
    assert.match(setup(a),/trust/i)
    assert.equal(fs.existsSync(output(a)),false)
    assert.match(setup(repo,'--trust'),/approved/i)
    assert.match(hook(a,root),/untouched/)
    assert.equal(fs.existsSync(output(a)),false)
    assert.match(setup(a),/installed/)
    fs.writeFileSync(path.join(output(a),'.package-lock.json'),'modified')
    fs.appendFileSync(path.join(b,'package-lock.json'),'\n')
    assert.match(hook(b,repo),/cloned/)
    assert.notEqual(fs.readFileSync(path.join(output(b),'.package-lock.json'),'utf8'),'modified')
    assert.match(setup(b),/untouched/)
    assert.match(setup(repo,'--revoke'),/revoked/i)
    assert.match(setup(c),/trust/i)
    assert.equal(fs.existsSync(output(c)),false)
    assert.match(setup(repo,'--trust'),/approved/i)
    const lockC = path.join(c,'package-lock.json')
    fs.writeFileSync(lockC,JSON.stringify({...lock,name:'changed'}))
    assert.match(setup(c),/trust/i)
    assert.equal(fs.existsSync(output(c)),false)
    fs.writeFileSync(lockC,JSON.stringify(lock))
    const base = path.join(root,'Library','Caches','DevCommand','npm')
    const [key] = fs.readdirSync(base)
    const packageFile = path.join('demo-fixture','package.json')
    fs.writeFileSync(path.join(base,key,packageFile),'modified')
    assert.match(setup(c),/installed/)
    assert.equal(JSON.parse(fs.readFileSync(path.join(output(c),packageFile))).name,'demo-fixture')
    assert.match(setup(nested(a)),/trust/i)
    assert.match(setup(nested(repo),'--trust'),/approved/i)
    assert.match(setup(nested(a)),/installed/)
    assert.match(setup(nested(b)),/cloned/)
    fs.writeFileSync(path.join(e,'.npmrc'),'fund=false')
    assert.match(setup(e),/untouched/)
    assert.equal(fs.existsSync(output(e)),false)
    assert.equal(fs.realpathSync(output(d)),repo)
    fs.writeFileSync(path.join(c,'package.json'),JSON.stringify({...manifest,workspaces:['web app']}))
    assert.match(setup(nested(c)),/untouched/)
    assert.equal(fs.existsSync(output(nested(c))),false)
    fs.writeFileSync(path.join(nested(d),'package.json'),JSON.stringify({...manifest,scripts:{postinstall:'echo fixture'}}))
    assert.match(setup(nested(d)),/untouched/)
    assert.equal(fs.existsSync(output(nested(d))),false)
    fs.renameSync(path.join(e,'.npmrc'),path.join(e,'saved-config'))
    fs.symlinkSync(lockC,path.join(e,'alternate-lock'))
    fs.renameSync(path.join(e,'alternate-lock'),path.join(nested(e),'package-lock.json'))
    assert.match(setup(nested(e)),/untouched/)
    assert.equal(fs.existsSync(output(nested(e))),false)
    console.log('Setup fixture passed')
} finally {
    fs.rmSync(root,{recursive:true,force:true})
}
