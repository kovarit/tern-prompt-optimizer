local engine = require('./engine')
local draft = require('./draft')
local history = require('./history')
local running, echo, undo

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
    job.child:kill()
    tern.chrome.refresh()
end

-- Write once, observe the editor up to 1.6 s. Never replay an edit to obtain a receipt.
local function apply(cx, target, before, after, restoring)
    if running or echo or not draft.replace(cx, target, before, after) then
        return warn(cx, '焦点或草稿已变化，未覆盖输入框')
    end
    local count = 0
    local function observe(fresh)
        count += 1
        local live = draft.read(fresh, target.pane)
        local same = live and live.sf == target.sf and live.id == target.id and live.model == target.model
        if same and live.text == before and count < 16 then
            echo = tern.timer(100, observe)
            return
        end
        echo = nil
        if same and live.text == after then
            undo = if restoring then nil else {target = target, original = before, result = after}
            if fresh.session:focused() == target.pane then
                fresh:toast('success', if restoring then '已恢复原文' else '已回填，未发送 · 悬停组件可恢复原文')
            end
        elseif fresh.session:focused() == target.pane then
            warn(fresh, '未确认编辑结果或草稿有变化，未重试')
            if same and live.text == before and not restoring then preview(fresh, target.pane, after) end
        end
        tern.chrome.refresh()
    end
    echo = tern.timer(100, observe)
    tern.chrome.refresh()
end

local function valid(cx, req)
    return cx and not running and not echo and cx.session:focused() == req.pane
        and (not req.target or draft.matches(cx, req.target, req.text))
end

local function offer(cx, req, result)
    local function accept(fresh)
        if not valid(fresh, req) then return end
        if not req.target then return preview(fresh, req.pane, result.text) end
        apply(fresh, req.target, req.text, result.text, false)
    end
    if req.target and result.text == req.text then return cx:toast('info', '草稿已清晰，未修改') end
    if not result.reason then return accept(cx) end
    -- Tern prompts are single-line. The comparison is not used as replacement text.
    local diff = ('原文：' .. req.text .. '\n候选：' .. result.text):gsub('\r?\n', ' ↵ ')
    cx:prompt({placeholder = result.reason .. ' · Enter 核对，Esc 放弃', value = diff, action = '核对后选择'})
        :next(function(value, _, fresh)
            if value ~= diff or not valid(fresh, req) then return end
            fresh:pick({placeholder = result.reason, items = {{label = '保留原稿'}, {label = '使用候选稿', accept = true}}})
                :next(function(choice, _, current)
                    if choice and choice.accept then accept(current) end
                end)
        end)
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
    if not ok then return warn(cx, '无法启动本地检查或 OMP，请核对安装路径') end
    job.child = child
    job.timer = tern.timer(if req.mode == 'deep' or req.mode == 'engineering' then 90000 else 45000, function(fresh)
        if running == job then cancel(); warn(fresh, '优化超时，已保留原稿') end
    end)
    running = job
    tern.chrome.refresh()
end

local function authorize(cx, req, plan)
    local function send(fresh, withHistory)
        if not valid(fresh, req) then return end
        if not withHistory then plan.data = {draft = req.text}; plan.status = '仅草稿' end
        fresh:toast('info', plan.provider .. ' · ' .. plan.status)
        launch(fresh, req, engine.request, plan, plan.status, function(current, answer)
            local input = {op = 'inspect', mode = req.mode, draft = req.text, context = plan.data, answer = answer}
            launch(current, req, engine.check, input, '核对结果', function(done, result) offer(done, req, result) end)
        end)
    end
    if not plan.consent then return send(cx, true) end
    local items = {}
    for index, label in ipairs(plan.consent.choices) do table.insert(items, {label = label, index = index}) end
    cx:pick({placeholder = plan.consent.title, items = items}):next(function(choice, _, fresh)
        if choice and choice.index > 1 then send(fresh, choice.index == 3) end
    end)
end

local function withText(cx, pane, target, text, mode)
    if not text or not text:find('%S') or cx.session:focused() ~= pane then return end
    if #text > 96000 or (utf8.len(text) or math.huge) > 24000 then return warn(cx, '草稿超过 24,000 字符') end
    local solo = mode == 'solo'
    if solo then mode = 'auto' end
    local req = {pane = pane, target = target, text = text, mode = mode}
    local rows, incomplete
    if not solo then rows, incomplete = history.read(cx, target, engine.modes[mode], engine.resets) end
    local source = target and target.model and target.model:match('^([%w_%-]+)/')
    local input = {op = 'prepare', mode = mode, draft = text, source = source, rows = rows, incomplete = incomplete}
    launch(cx, req, engine.check, input, '本地检查', function(fresh, plan) authorize(fresh, req, plan) end)
end

local function optimize(cx, mode, manual)
    if echo then return warn(cx, '正在确认编辑结果') end
    if running then cancel(); return cx:toast('info', '已取消优化') end
    local pane = cx.session:focused()
    if not pane then return warn(cx, '请先选择一个窗格') end
    if not manual then
        local target, reason = draft.read(cx, pane)
        if reason then return warn(cx, reason) end
        if target and target.text:find('%S') then return withText(cx, pane, target, target.text, mode) end
    end
    local selection = cx.session:selection(pane, {max_chars = 24000})
    if selection and selection.chars_clipped then return warn(cx, '选区过长，请分段优化') end
    local selected = selection and selection.text
    if selected and selected:find('%S') then return withText(cx, pane, nil, selected, mode) end
    cx:prompt({icon = 'sparkle', placeholder = '输入要优化的文字 · 结果仅预览和复制', action = '优化'})
        :next(function(value, _, fresh)
            if fresh then withText(fresh, pane, nil, value, mode) end
        end)
end

local function restore(cx)
    if not undo then return warn(cx, '没有可恢复的原文') end
    apply(cx, undo.target, undo.result, undo.original, true)
end

tern.command({id = 'rewrite', title = '优化提示词 / 取消优化', icon = 'sparkle', run = function(cx) optimize(cx, 'auto') end})
tern.command({id = 'copy', title = '优化选区或手动输入（仅复制）', icon = 'copy', run = function(cx) optimize(cx, 'auto', true) end})
tern.command({id = 'undo', title = '恢复优化前的提示词', run = restore})
tern.chrome.widget('rewrite', {
    name = '优化提示词', icon = 'sparkle', description = '智能优化，悬停选择模式。只回填或复制，不发送。',
    render = function(pane)
        local actions = {{id = 'solo', label = '仅草稿'}, {id = 'manual', label = '选区 / 输入'}}
        if undo and pane and undo.target.pane == pane.pane then table.insert(actions, {id = 'undo', label = '恢复原文'}) end
        return {
            text = if echo then '确认回填中' elseif running then running.label .. ' · 取消' else '优化提示词',
            tone = 'accent', command = 'plugin.prompt-optimizer.rewrite',
            card = if running or echo then {{text = if echo then '等待编辑器回显' else '单击取消 · 保留原稿'}} else {
                {text = '智能优化 · 默认结合当前对话', heading = true},
                {id = 'mode', text = '本次', actions = {{id = 'light', label = '润色'}, {id = 'engineering', label = '工程'}, {id = 'deep', label = '深度'}}},
                {text = '智能最多 8 条 · 工程 12 条 · 深度 20 条'},
                {text = '润色、仅草稿、选区 / 输入不附历史'},
                {id = 'tools', text = '草稿', actions = actions},
            },
        }
    end,
})
tern.on('widget_action', function(ev, cx)
    if ev.widget ~= 'rewrite' then return false end
    if ev.act == 'undo' then restore(cx)
    elseif ev.act == 'manual' then optimize(cx, 'auto', true)
    elseif ev.act == 'solo' or ev.row == 'mode' then optimize(cx, ev.act) end
    return true
end)
tern.on('unload', function()
    cancel()
    if echo then echo:cancel() end
end)
