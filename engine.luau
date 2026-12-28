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

function engine.prepare(input, done)
    local response
    return spawn(bridge, input, function(value) response = value end, function(cx, code)
        if code ~= 0 or not response then return done(cx, nil, '准备请求失败，请检查 Bun 和插件策略') end
        done(cx, response, response.error)
    end)
end

function engine.catalog(_, done)
    tern.process.run({omp, 'models', '--no-extensions', '--json'}, {timeout_ms = 15000}, function(result, cx)
        local ok, data = pcall(tern.json.decode, result.stdout)
        if result.status ~= 0 or not ok then
            return done(cx, nil, '无法获取模型目录，请检查 OMP 登录或重试')
        end
        done(cx, data)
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
        if msg.stopReason ~= 'stop' or msg.provider ~= plan.provider or type(msg.model) ~= 'string'
            or msg.provider .. '/' .. msg.model ~= plan.model then return end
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
