local engine = require('./engine')
local prefs = require('./preferences')
local modes = engine.modes
local settings = {}
local active

local icons = {
    default='sparkle', history='history', budget='sliders', advanced='sliders', strategy='layers',
    auto='wand', light='pen', engineering='code', deep='brain', unified='unified',
    refresh='repeat', test='plug', reset='undo', save='save', cancel='x', follow='link', manual='keyboard',
}
local function option(id, label, detail, group, current)
    return {id=id, label=label, detail=detail, group=group, current=current, icon=icons[id] or 'cpu'}
end

local function describe(choice)
    if choice.model == 'follow' then return '跟随当前聊天 · 自动' end
    return choice.model .. ' · ' .. prefs.level(choice.effort)
end

function settings.close()
    if not active then return end
    if active.timer then active.timer:cancel() end
    if active.child then active.child:kill() end
    active = nil
end

-- One editor transaction per window. Nested Esc cancels one field, main Esc discards the draft.
function settings.open(cx, currentModel, onSaved)
    settings.close()
    local pane = cx.session:focused()
    local s, problem = prefs.read()
    if not s then
        if problem:find('kv.json', 1, true) then return cx:toast('warning', problem) end
        local old = tern.kv.get('preferences.v1')
        s = prefs.defaults()
        s.revision = if type(old) == 'table' then old.revision else nil
    end
    local revision = s.revision
    local session = {}
    active = session
    local menu
    local dirty = problem ~= nil
    local function alive(c)
        return active == session and c and c.session:focused() == pane
    end
    local function back(c, message)
        if message then c:toast('warning', message) end
        menu(c)
    end
    local function pick(c, title, rows, done, top)
        c:pick({placeholder=title, items=rows}):next(function(item, _, fresh)
            if not alive(fresh) then return end
            if item then done(fresh, item.id)
            elseif top then settings.close()
            else menu(fresh) end
        end)
    end
    local function changed(c)
        dirty = true
        menu(c)
    end
    local function confirm(c, title, label, yes)
        pick(c, title, {option('no', '取消'), option('yes', label)}, function(f, id)
            if id == 'yes' then yes(f) else menu(f) end
        end)
    end
    local function catalog(c, done)
        c:toast('info', '读取 OMP 模型目录…')
        local ok = pcall(engine.catalog, nil, function(f, data, failure)
            if not alive(f) then return end
            local list = prefs.catalog(data)
            if not list then return back(f, failure or '未找到可精确选择的模型，请检查 OMP 账户') end
            done(f, list)
        end)
        if not ok then back(c, '无法启动 OMP') end
    end
    local function setChoice(c, mode, choice)
        if mode == 'unified' then
            s.common, s.strategy = choice, 'unified'
        else
            s.custom[mode], s.strategy = choice, 'custom'
        end
        changed(c)
    end
    local function effort(c, mode, item, selected)
        local rows = {}
        for _, level in ipairs(item.efforts) do
            table.insert(rows, option(level, prefs.level(level), if level == 'auto' then '由 OMP 决定' else nil,
                item.id, item.id == selected.model and level == selected.effort))
        end
        pick(c, '选择推理强度 · Esc 返回设置', rows, function(f, level)
            setChoice(f, mode, {model=item.id, effort=level})
        end)
    end
    local function choose(c, mode)
        local selected = if mode == 'unified' then s.common or modes.auto else s.custom[mode] or modes[mode]
        catalog(c, function(f, list)
            local rows = {
                option('follow', '跟随当前聊天模型', '精确匹配 · 强度自动', '选择方式', selected.model == 'follow'),
                option('manual', '手动输入模型 ID', '必须与目录完全一致'),
            }
            for _, item in ipairs(list.list) do
                table.insert(rows, option(item.id, item.id, nil, item.provider, selected.model == item.id))
            end
            local name = if mode == 'unified' then '统一模型' else modes[mode].label
            pick(f, name .. ' · 搜索提供商或模型', rows, function(nextCx, id)
                if id == 'follow' then return setChoice(nextCx, mode, {model='follow', effort='auto'}) end
                if id ~= 'manual' then return effort(nextCx, mode, list.byId[id], selected) end
                nextCx:prompt({placeholder='提供商/模型 ID · 不要输入密钥', action='核对目录'}):next(function(value, _, fresh)
                    if not alive(fresh) then return end
                    if not value then return menu(fresh) end
                    local item = list.byId[value:match('^%s*(.-)%s*$')]
                    if not item then return back(fresh, '目录中没有这个完整 ID，未更改模型') end
                    effort(fresh, mode, item, selected)
                end)
            end)
        end)
    end
    local function modeList(withLight)
        local rows = {}
        for _, mode in ipairs(prefs.order) do
            if withLight or mode ~= 'light' then
                local budget = s.budgets[mode] or modes[mode]
                local info = if withLight then describe(prefs.route(s, mode, false)) else `{budget.messages} 条 / {budget.chars} 字符`
                table.insert(rows, option(mode, modes[mode].label, info, nil, mode == s.default))
            end
        end
        return rows
    end
    local function editBudget(c, mode)
        local b = s.budgets[mode] or modes[mode]
        c:prompt({placeholder='消息数 1–40，字符 1000–48000 · 输入 0 0 关闭', value=`{b.messages} {b.chars}`, action='应用到草案'})
            :next(function(value, _, f)
                if not alive(f) then return end
                if not value then return menu(f) end
                local n, chars = value:gsub('，', ','):match('^%s*(%d+)[%s,]+(%d+)%s*$')
                n, chars = tonumber(n), tonumber(chars)
                if not prefs.validBudget(n, chars) then return back(f, '需 1–40 条、1000–48000 字符，或 0 0 关闭；未更改') end
                s.budgets[mode] = {messages=n, chars=chars}
                changed(f)
            end)
    end
    local function test(c, mode)
        catalog(c, function(f, list)
            local route, why = prefs.resolve(prefs.route(s, mode, true), currentModel(f), list)
            if not route then return back(f, why) end
            confirm(f, '测试当前设置 · 仅发固定文本 OK，可能计费', '测试 ' .. describe(route), function(nextCx)
                if not alive(nextCx) then return end
                nextCx:toast('info', '正在测试连接 · 不读取聊天历史')
                local function complete(fresh, result, failure)
                    if active ~= session or not session.timer then return end
                    session.timer:cancel()
                    session.timer, session.child = nil, nil
                    if not alive(fresh) then return end
                    local success = result and result:find('%S')
                    fresh:toast(if success then 'success' else 'warning', if success then '模型已完整响应 · 设置尚未保存' else failure or '测试失败')
                    menu(fresh)
                end
                local ok, child = pcall(engine.request, {provider=route.provider, model=route.model, effort=route.effort,
                    prompt='Reply with OK only.', data={draft='OK'}}, complete)
                if not ok then return back(nextCx, '无法启动 OMP') end
                session.child = child
                session.timer = tern.timer(45000, function(fresh)
                    child:kill()
                    complete(fresh, nil, '模型连接测试超时')
                end)
            end)
        end)
    end
    local function save(c)
        local function write(f)
            local ok, why = prefs.save(s, revision)
            settings.close()
            if not ok then return f:toast('warning', why) end
            onSaved(s)
            f:toast('success', '已保存 · 下次优化生效')
        end
        if s.strategy == 'recommended' then return write(c) end
        catalog(c, function(f, list)
            local choices = if s.strategy == 'unified' then {s.common} else s.custom
            for _, choice in choices do
                if choice.model ~= 'follow' then
                    local valid, why = prefs.resolve(choice, nil, list)
                    if not valid then return back(f, why) end
                end
            end
            write(f)
        end)
    end
    local action
    local function advanced(c)
        local rows = {
            option('strategy', '模型策略', prefs.strategies[s.strategy], '模型与推理强度'),
        }
        if s.strategy == 'unified' then
            table.insert(rows, option('unified', '统一模型', describe(s.common), '模型与推理强度'))
        else
            for _, mode in ipairs(prefs.order) do
                local group = if s.strategy == 'custom' then '独立配置' else '选择下列模型将切换为独立配置'
                table.insert(rows, option(mode, modes[mode].label, describe(prefs.route(s,mode,false)), group))
            end
        end
        table.insert(rows, option('budget', '历史条数与字符预算', '分模式设置', '上下文'))
        table.insert(rows, option('refresh', '刷新模型列表', '重新读取 OMP 目录', '工具'))
        table.insert(rows, option('test', '测试连接', '需要确认 · 可能消耗额度', '工具'))
        pick(c, '模型与高级设置 · Esc 返回', rows, action)
    end
    action = function(c, id)
        if id == 'advanced' then return advanced(c) end
        if id == 'save' then return save(c) end
        if id == 'cancel' then return settings.close() end
        if id == 'default' then
            return pick(c, '单击底栏时使用', modeList(true), function(f, mode) s.default = mode; changed(f) end)
        end
        if id == 'strategy' then
            local items = {}
            for _, k in ipairs({'recommended','unified','custom'}) do
                local detail = if k == 'recommended' then '使用随包预设' elseif k == 'unified' then '所有模式共用' else '分模式选模型和强度'
                table.insert(items, option(k, prefs.strategies[k], detail, nil, k == s.strategy))
            end
            return pick(c, '模型策略 · 切换不清除其他方案', items, function(f, k)
                if k == 'unified' and not s.common then return choose(f, k) end
                s.strategy = k
                changed(f)
            end)
        end
        if modes[id] or id == 'unified' then return choose(c, id) end
        if id == 'test' then return pick(c, '测试哪种模式？使用当前设置草案', modeList(true), test) end
        if id == 'refresh' then return catalog(c, function(f, list)
            f:toast('info', `已重新读取 {#list.list} 个模型 · 目录不保证调用权限`)
            menu(f)
        end) end
        if id == 'budget' then return pick(c, '历史上限 · 润色始终不附历史', modeList(false), editBudget) end
        if id == 'reset' then return confirm(c, '恢复插件预设 · 保存后才生效', '恢复默认设置', function(f)
            s = prefs.defaults()
            changed(f)
        end) end
        if id == 'history' then s.history = not s.history; changed(c) end
    end
    menu = function(c)
        local rows = {
            option('default', '默认优化模式', modes[s.default].label, '常规'),
            option('history', '结合历史上下文', if s.history then '已开启' else '已关闭', '常规'),
            option('advanced', '模型与高级设置', prefs.strategies[s.strategy] .. ' · 推理强度 / 历史预算', '常规'),
            option('reset', '恢复默认设置', nil, '工具'),
        }
        table.insert(rows, option('cancel', '取消并退出', 'Esc'))
        if dirty then table.insert(rows, 1, option('save', '保存设置', '下次优化生效')) end
        pick(c, if dirty then '插件设置 · 未保存 · Esc 放弃全部' else '插件设置 · 输入关键词搜索', rows, action, true)
    end
    if problem then
        pick(cx, problem, {option('cancel', '取消'), option('reset', '恢复默认并保存')}, function(f, id)
            if id == 'reset' then save(f) else settings.close() end
        end, true)
    else menu(cx) end
end

return settings
