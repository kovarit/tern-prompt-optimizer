local engine = {}
local home = tern.getenv('USERPROFILE')
local root = tern.plugin.dir
local policy = tern.json.decode(tern.fs.read(root .. '/prompt-optimizer.json', 65536))
engine.modes = policy.modes
engine.resets = policy.rules.reset
local bridge = {home .. '/.bun/bin/bun.exe', '--no-install', '--no-env-file', root .. '/runtime/bridge.ts'}
local managed = tern.getenv('LOCALAPPDATA') .. '/Tern/omp/bin/omp.exe'
local omp = if tern.fs.exists(managed) then managed else 'omp'

-- Window owns the only active child. All data crosses local process boundaries via stdin.
local function spawn(argv, input, consume, finish)
    local child = tern.process.spawn(argv, {
        split = 'lines',
        stdout = function(line)
            local ok, event = pcall(tern.json.decode, line)
            if ok and type(event) == 'table' then consume(event) end
        end,
        exit = function(status, cx) finish(cx, status.status) end,
    })
    local ok = pcall(function()
        child:write(tern.json.encode(input) .. '\n')
        child:close_stdin()
    end)
    if not ok then child:kill(); error('stdin failed') end
    return child
end

function engine.check(input, done)
    local response
    return spawn(bridge, input, function(value) response = value end, function(cx, code)
        if code ~= 0 or not response then return done(cx, nil, '本地检查失败，请检查 Bun 和共享策略') end
        done(cx, response, response.error)
    end)
end

function engine.request(plan, done)
    local result
    return spawn({
        omp, '-p', '--mode', 'json', '--model', plan.model, '--thinking', plan.effort,
        '--no-tools', '--no-extensions', '--no-session', '--no-skills', '--no-context-files',
        '--no-rules', '--no-title', '--no-prewalk', '--system-prompt', plan.prompt,
    }, plan.data, function(event)
        local msg = event.message
        if event.type ~= 'message_end' or not msg or msg.role ~= 'assistant' then return end
        result = nil
        if msg.stopReason ~= 'stop' then return end
        local parts = {}
        for _, block in ipairs(msg.content) do
            if block.type == 'text' then table.insert(parts, block.text) end
        end
        result = table.concat(parts)
    end, function(cx, code)
        if code ~= 0 or not result then return done(cx, nil, plan.model .. ' 未返回完整结果') end
        done(cx, result)
    end)
end

return engine
