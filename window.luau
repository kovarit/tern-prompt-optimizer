local engine = require('./engine')
local draft = require('./draft')
local history = require('./history')
local prefs = require('./preferences')
local settings = require('./settings')
local card = require('./card')
local config = prefs.read()
local running, echo, undo, pending, watch

local function clearUndo()
    if watch then watch:cancel(); watch = nil end
    undo = nil
    tern.chrome.refresh()
end

-- Tern has no composer-change event. Observe only while this draft is visible;
-- the command itself always rechecks the live editor before writing.
local function watchUndo(cx)
    watch = nil
    if not undo or cx.session:focused() ~= undo.target.pane then return end
    if not draft.matches(cx, undo.target, undo.result) then return clearUndo() end
    watch = tern.timer(1000, watchUndo)
end

local function update(value)
    config = value
    tern.chrome.refresh()
end

local function currentModel(cx)
    local pane = cx.session:focused()
    local target = pane and draft.read(cx, pane)
    return target and target.model
end

local function warn(cx, text)
    cx:toast('warning', text)
end

local function preview(cx, pane, text)
    local line = text:gsub('\r?\n', ' ↵ ')
    cx:prompt({icon = 'sparkle', placeholder = '预览 · Enter 复制全文，Esc 放弃', value = line, action = '复制全文'})
        :next(function(value, _, fresh)
            if fresh and fresh.session:focused() == pane and value and value:find('%S') then
                fresh:copy(if value == line then text else value)
                fresh:toast('success', '已复制，请粘贴到目标输入框')
            end
        end)
end

local function cancel()
    local job = running
    if not job then return end
    running = nil
    job.timer:cancel()
    if job.child then job.child:kill() end
    tern.chrome.refresh()
end

-- Right to left, one acknowledged edit per changed text region. Never replay a lost receipt.
local function apply(cx, target, before, after, restoring)
    -- A decoded JSON array has a protected metatable and cannot be cloned on undo.
    local expected = table.move(before, 1, #before, 1, table.create(#before))
    local index, count, changed = #after, 0, false
    local function interrupted(fresh, reason)
        if changed then
            return warn(fresh, if restoring then '撤回中断，请检查原输入框中已恢复的部分'
                else '回填中断，请检查原输入框中已回填的部分')
        end
        warn(fresh, reason)
    end
    local advance
    local function observe(fresh)
        echo = nil
        local live = draft.read(fresh, target.pane)
        count += 1
        if count < 16 and draft.same(live, target, expected) then
            echo = tern.timer(100, observe)
            return
        end
        expected[index] = after[index]
        if draft.same(live, target, expected) then
            changed = true
            index -= 1
            advance(fresh)
        elseif changed or fresh.session:focused() == target.pane then
            interrupted(fresh, if restoring then '未确认撤回结果，请检查原输入框' else '未确认回填结果，请检查原输入框')
        end
        tern.chrome.refresh()
    end
    advance = function(fresh)
        while index > 0 and expected[index] == after[index] do index -= 1 end
        if index == 0 then
            if not changed then return fresh:toast('info', '草稿已清晰，未修改') end
            if not restoring then
                undo = {target = target, result = after}
                watch = tern.timer(1000, watchUndo)
            end
            if fresh.session:focused() == target.pane then
                fresh:toast('success', if restoring then '已恢复原文' else '已回填，未发送')
            end
            return
        end
        if not draft.replace(fresh, target, expected, index, after[index]) then
            return interrupted(fresh, '焦点或图文已变化，未覆盖输入框')
        end
        if not changed then clearUndo() end
        count = 0
        echo = tern.timer(100, observe)
    end
    advance(cx)
    tern.chrome.refresh()
end

local function valid(cx, req)
    if pending ~= req.token or not cx or running or echo or cx.session:focused() ~= req.pane then return false end
    local latest = prefs.read()
    if not latest or latest.revision ~= req.config.revision then
        pending = nil
        update(latest)
        warn(cx, '设置已变化，请重新优化')
        return false
    end
    if req.target then return draft.matches(cx, req.target, req.target.parts) end
    return not req.follow or currentModel(cx) == req.follow
end

local function offer(cx, req, answer)
    local text = answer:match('^%s*(.-)%s*$')
    -- A segmented answer is a JSON envelope. Fences inside its strings belong to the user.
    local segmented = req.target and not req.target.single
    if segmented or not req.text:match('^%s*```') then
        local tag, body = text:match('^```(%a*)[ \t]*\r?\n(.-)\r?\n```$')
        if body then
            local envelope = segmented and (tag == '' or tag:lower() == 'json')
            local plain = tag == '' or tag == 'text' or tag == 'md' or tag == 'markdown' or tag == 'prompt'
            if envelope or (plain and not body:find('```', 1, true)) then
                text = body:match('^%s*(.-)%s*$')
            end
        end
    end
    if text == '' then return warn(cx, '模型未返回正文，已保留原稿') end
    if not req.target then return preview(cx, req.pane, text) end
    local result = draft.result(req.target, text)
    if not result then return warn(cx, '改写结果与草稿结构不符，已保留原稿') end
    apply(cx, req.target, req.target.parts, result, false)
end

local function launch(cx, req, run, input, label, nextStep)
    if not valid(cx, req) then return end
    local job = {label = label}
    local ok, child = pcall(run, input, function(fresh, result, failure)
        if running ~= job then return end
        running = nil
        job.timer:cancel()
        tern.chrome.refresh()
        if not valid(fresh, req) then return end
        if failure then return warn(fresh, failure) end
        nextStep(fresh, result)
    end)
    if not ok then return warn(cx, '无法启动 Bun 或 OMP，请核对安装路径') end
    job.child = child
    job.timer = tern.timer(if req.mode == 'deep' or req.mode == 'engineering' then 90000 else 45000, function(fresh)
        if running == job then cancel(); warn(fresh, '优化超时，已保留原稿') end
    end)
    running = job
    tern.chrome.refresh()
end

local function withText(cx, pane, target, text, mode, snapshot)
    if not text or not text:find('%S') or cx.session:focused() ~= pane then return end
    if #text > 96000 or (utf8.len(text) or math.huge) > 24000 then return warn(cx, '草稿超过 24,000 字符') end
    local withoutHistory = not target or mode == 'solo' or mode == 'light' or not snapshot.history
    if mode == 'solo' then mode = 'auto' end
    local choice = prefs.route(snapshot, mode, withoutHistory)
    local model = target and target.model
    if not target and choice.model == 'follow' then model = currentModel(cx) end
    local req = {pane=pane, target=target, text=text, mode=mode, config=snapshot,
        follow=if choice.model == 'follow' then model else nil}
    req.token = {}
    pending = req.token
    launch(cx, req, engine.catalog, nil, '核对模型', function(fresh, data)
        local catalog = prefs.catalog(data)
        if not catalog then return warn(fresh, 'OMP 未列出可用模型，请检查账户和插件设置') end
        local route, failure = prefs.resolve(choice, model, catalog)
        if not route then return warn(fresh, failure) end
        local rows, incomplete = history.read(fresh, target, route, engine.resets)
        local input = {mode=mode, draft=if target and not target.single then target.parts else text,
            imageCount=if target then #target.images else 0,
            route=route, withoutHistory=withoutHistory, rows=rows, incomplete=incomplete}
        launch(fresh, req, engine.prepare, input, '整理上下文', function(nextCx, plan)
            if plan.model ~= route.model or plan.provider ~= route.provider or plan.effort ~= route.effort then
                return warn(nextCx, '请求模型与所选模型不一致，已停止')
            end
            launch(nextCx, req, engine.request, plan, plan.status, function(current, answer)
                offer(current, req, answer)
            end)
        end)
    end)
end

local function optimize(cx, mode, manual)
    if echo then return warn(cx, '正在确认编辑结果') end
    if running then cancel(); return cx:toast('info', '已取消优化') end
    pending = nil
    settings.close()
    local snapshot, failure = prefs.read()
    if not snapshot or not config or snapshot.revision ~= config.revision then update(snapshot) end
    if not snapshot then return warn(cx, failure) end
    mode = mode or snapshot.default
    local pane = cx.session:focused()
    if not pane then return warn(cx, '请先选择一个窗格') end
    if not manual then
        local target, reason = draft.read(cx, pane)
        if reason then return warn(cx, reason) end
        if target and target.text:find('%S') then return withText(cx, pane, target, target.text, mode, snapshot) end
        if target and #target.images > 0 then return cx:toast('info', '只有图片，没有可优化的文字') end
    end
    local selection = cx.session:selection(pane, {max_chars = 24000})
    if selection and selection.chars_clipped then return warn(cx, '选区过长，请分段优化') end
    local selected = selection and selection.text
    if selected and selected:find('%S') then return withText(cx, pane, nil, selected, mode, snapshot) end
    cx:prompt({icon = 'sparkle', placeholder = '输入要优化的文字 · 结果仅预览和复制', action = '优化'})
        :next(function(value, _, fresh)
            if fresh then withText(fresh, pane, nil, value, mode, snapshot) end
        end)
end

local function restore(cx)
    if not undo then return warn(cx, '没有可恢复的原文') end
    if running or echo then return warn(cx, '请先完成或取消当前优化') end
    if cx.session:focused() ~= undo.target.pane then return warn(cx, '请回到原输入框') end
    if not draft.matches(cx, undo.target, undo.result) then
        clearUndo()
        return warn(cx, '草稿已变化，未覆盖输入框')
    end
    pending = nil
    apply(cx, undo.target, undo.result, undo.target.parts, true)
end

local function configure(cx)
    if running or echo then return warn(cx, '请等待优化完成或先取消') end
    pending = nil
    settings.open(cx, currentModel, update)
end

local function help(cx)
    cx:open(tern.plugin.dir .. '/docs/usage.md', 'beside')
end

tern.command({id = 'rewrite', title = '优化提示词 / 取消优化', icon = 'sparkle', run = function(cx) optimize(cx) end})
tern.command({id = 'copy', title = '优化选区或手动输入（仅复制）', icon = 'copy', run = function(cx) optimize(cx, 'auto', true) end})
tern.command({id = 'undo', title = '撤回优化 · 恢复原文', icon = 'undo', run = restore})
tern.command({id = 'settings', title = '提示词优化 · 插件设置', run = configure})
tern.command({id = 'help', title = '提示词优化 · 使用说明', run = help})
tern.chrome.widget('rewrite', {
    name = '优化提示词', icon = 'sparkle', description = '单击按默认模式优化，悬停执行一次或打开设置。',
    render = function(pane)
        local status = if echo then '确认回填中' elseif running then running.label .. ' · 取消' else nil
        return card(config, undo and pane and undo.target.pane == pane.pane, status)
    end,
})
tern.chrome.widget('undo', {
    name = '撤回优化', icon = 'undo', description = '仅在原输入框仍是本次优化结果时显示。',
    render = function(pane)
        if not undo or running or echo or not pane or pane.pane ~= undo.target.pane then return nil end
        return {text = '撤回优化', command = 'plugin.prompt-optimizer.undo', title = '恢复本次优化前的草稿'}
    end,
})
tern.on('focus', function(ev, cx)
    if undo and not watch and ev.pane == undo.target.pane then watchUndo(cx) end
end)
tern.on('pane_closed', function(ev)
    if undo and ev.pane == undo.target.pane then clearUndo() end
end)
tern.on('widget_action', function(ev, cx)
    if ev.widget ~= 'rewrite' then return false end
    if ev.act == 'settings' then configure(cx)
    elseif ev.act == 'help' then help(cx)
    elseif ev.act == 'undo' then restore(cx)
    elseif ev.act == 'manual' then optimize(cx, 'auto', true)
    elseif ev.act == 'solo' or (ev.row == 'mode' and engine.modes[ev.act]) then optimize(cx, ev.act) end
    return true
end)
tern.on('unload', function()
    settings.close()
    cancel()
    if echo then echo:cancel() end
    if watch then watch:cancel() end
end)
