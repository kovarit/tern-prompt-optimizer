-- Run from the plugin root: lune run runtime/editor.test.luau
-- Drive the real window commands with a synthetic TSP editor and a manually advanced clock.
local fs = require('@lune/fs')
local luau = require('@lune/luau')
local serde = require('@lune/serde')
local json = {decode = function(s) return serde.decode('json', s) end}
local draft = luau.load(fs.readFile('draft.luau'), {debugName='draft.luau', environment={tern={json=json}}})()
local window = fs.readFile('window.luau')
local function fixture(left, right, acp)
    local editor = {sendable = true}
    local card = {k='card', id='image1', p={role='omp.composer.chip', kind='image'},
        c={{k='image',p={blob='test-image'}}}}
    local doc = {surface={id=if acp then 'acp' else 's:1'}, main={p={role='omp.editor'}, c={
        {p={role='omp.composer.chips'},c={card}},
        {p={role='omp.composer.line'},c={{k='editor',id='input',p=editor}}},
    }}}
    local function render()
        if acp then editor.text = left; return end
        local pos = utf8.len(left)
        editor.text = left .. '#1' .. right
        editor.decor = {{from=pos,to=pos+2,atom=true,richAtom={type='image'},blob='test-image'}}
    end
    render()
    local f = {focus=1, writes=0, alerts={}, editor=editor}
    local session = {
        focused=function() return f.focus end,
        surface=function() return doc end,
        event=function(_, _, e)
            assert(e.len == utf8.len(editor.text), 'stale edit length')
            f.writes += 1
            if f.drop then return end
            if e.from == 0 and e.to == utf8.len(left) then left = e.text
            elseif not acp and e.from == utf8.len(left)+2 and e.to == e.len then right = e.text
            else error('edit crossed an image') end
            render()
        end,
    }
    local cx = {session=session, toast=function(_, level, text)
        if level == 'warning' then table.insert(f.alerts, text) end
    end}
    local commands, callback, tick = {}, nil, nil
    local function ignore() end
    local api = {json=json, chrome={refresh=ignore,widget=ignore}, on=ignore,
        command=function(def) commands[def.id] = def.run end,
        timer=function(ms, fn)
            if ms == 100 then tick = fn end
            return {cancel=ignore}
        end,
    }
    local function schedule(_, done) callback = done end
    local route = {model='test', provider='local', effort='low'}
    local function resolve() return route end
    local modules = {
        ['./draft']=draft, ['./card']={}, ['./settings']={close=ignore}, ['./history']={read=ignore},
        ['./preferences']={read=function() return {revision=1,default='auto'} end,
            route=resolve,catalog=resolve,resolve=resolve},
        ['./engine']={catalog=schedule,prepare=schedule,request=schedule},
    }
    luau.load(window, {debugName='window.luau',environment={tern=api,require=function(path) return assert(modules[path]) end}})()
    function f.rewrite(answer)
        commands.rewrite(cx)
        if not answer then assert(not callback, 'invalid draft started a request'); return end
        callback(cx, {}); callback(cx, route); callback(cx, answer)
    end
    function f.tick()
        local fn = assert(tick, 'no pending receipt')
        tick = nil
        fn(cx)
    end
    function f.undo() commands.undo(cx) end
    return f
end

local code = '```ts\nconst a = 1\n```'
local response = serde.encode('json', {code .. '\n分析  ', '  看图'})
for _, answer in ipairs({response, '```\n'..response..'\n```', '```json\n'..response..'\n```', '```JSON\r\n'..response..'\r\n```'}) do
    local f = fixture(code .. ' ', '\t原文')
    f.rewrite(answer); f.tick(); f.tick()
    assert(f.editor.text == code .. '\n分析 #1\t看图')
    f.undo(); f.tick(); f.tick()
    assert(f.editor.text == code .. ' #1\t原文')
end
for _, bad in ipairs({'```json\n["x"]\n```', '["x",42]', '["x",""]', '["x","y"]\nextra', '```json\n["x","y"]', '["x","y\\u000b"]'}) do
    local f = fixture('a','b')
    f.rewrite(bad)
    assert(f.writes == 0 and #f.alerts == 1, bad)
end
for _, c in ipairs({'\11','\12','\0','\127'}) do
    for _, f in ipairs({fixture(c,'解释'),fixture('解释',c)}) do
        f.rewrite(nil)
        assert(f.writes == 0 and #f.alerts == 1)
    end
end
local inline = fixture('    旧文 \t', '\r\n旧文  ')
inline.rewrite('["新文","新文"]'); inline.tick(); inline.tick()
assert(inline.editor.text == '新文 \t#1\r\n新文')
local acp = fixture('    if (a) {\n        b();\n    }', nil, true)
acp.rewrite('请检查：\n    if (a) {\n        b();\n    }'); acp.tick()
assert(acp.editor.text == '请检查：\n    if (a) {\n        b();\n    }')
local single = fixture(' ', '```\nfoo\n```')
single.rewrite('```\nbar\n```'); single.tick()
assert(single.editor.text == ' #1```\nbar\n```')

for _, restore in ipairs({false,true}) do
    for _, stop in ipairs({'beforeWrite','timeout','mismatch'}) do
        local f = fixture('a','b')
        f.rewrite('["A","B"]')
        if restore then f.tick(); f.tick(); f.undo() end
        if stop == 'beforeWrite' then f.focus = 2 else f.drop = true end
        f.tick()
        f.focus = 2
        local writes = f.writes
        if stop == 'timeout' then for _ = 1,16 do f.tick() end
        elseif stop == 'mismatch' then f.editor.text ..= '用户新输入'; f.tick() end
        local partial = if restore then 'A#1b' else 'a#1B'
        assert(f.editor.text == partial .. (if stop == 'mismatch' then '用户新输入' else ''))
        assert(f.writes == writes and #f.alerts == 1, stop)
        assert(f.alerts[1]:find(if restore then '已恢复' else '已回填', 1, true), f.alerts[1])
    end
end
print('PASS: fenced segments, rejected replies, early control checks, whitespace, interrupted rewrite and undo')
