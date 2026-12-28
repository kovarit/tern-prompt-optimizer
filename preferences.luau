local modes = require('./engine').modes
local prefs = {order = {'auto', 'light', 'engineering', 'deep'}}
local key = 'preferences.v1'
local strategies = {recommended = '推荐配置', unified = '统一模型', custom = '独立配置'}
prefs.strategies = strategies
local levels = {off=true, minimal=true, low=true, medium=true, high=true, xhigh=true, max=true, persistent=true}

function prefs.level(value)
    return if value == 'auto' then '自动' else value
end

function prefs.defaults()
    return {default='auto', strategy='recommended', history=true, custom={}, budgets={}}
end

local function validModel(id)
    return type(id) == 'string' and #id <= 180 and id:match('^[%w_][%w_.%-]*/[%w_][%w_./%-]*$') ~= nil
end

local function validChoice(v)
    return type(v) == 'table' and ((v.model == 'follow' and v.effort == 'auto') or
        (validModel(v.model) and (levels[v.effort] or v.effort == 'auto')))
end

function prefs.validBudget(n, chars)
    return type(n) == 'number' and type(chars) == 'number' and n % 1 == 0 and chars % 1 == 0 and
        ((n == 0 and chars == 0) or (n >= 1 and n <= 40 and chars >= 1000 and chars <= 48000))
end

local function valid(s)
    if type(s) ~= 'table' or not modes[s.default] or not strategies[s.strategy] or type(s.history) ~= 'boolean'
        or type(s.custom) ~= 'table' or type(s.budgets) ~= 'table' then return false end
    if type(s.revision) ~= 'number' or s.revision < 1 or s.revision % 1 ~= 0 then return false end
    if (s.common ~= nil or s.strategy == 'unified') and not validChoice(s.common) then return false end
    for mode, v in s.custom do if not modes[mode] or not validChoice(v) then return false end end
    for mode, v in s.budgets do
        if not modes[mode] or mode == 'light' or type(v) ~= 'table' or not prefs.validBudget(v.messages, v.chars) then return false end
    end
    return true
end

-- An unreadable preference must never silently turn history back on.
function prefs.read()
    local ok, s = pcall(tern.kv.get, key)
    if not ok then return nil, '无法读取插件设置，请检查 kv.json' end
    if s == nil then return prefs.defaults() end
    if not valid(s) then return nil, '设置格式无效，请在插件设置中恢复默认' end
    s.preview = nil -- Retire the 2.3 field on the next explicit save.
    return s
end

function prefs.save(s, revision)
    local ok, old = pcall(tern.kv.get, key)
    if not ok then return false, '无法读取设置，未写入' end
    if (if type(old) == 'table' then old.revision else nil) ~= revision then return false, '设置已在其他窗口修改，请重新打开' end
    s.revision = if type(revision) == 'number' then math.max(1, math.floor(revision) + 1) else 1
    if not valid(s) then return false, '设置不完整，未保存' end
    if not pcall(tern.kv.set, key, s) then return false, '无法写入设置，请检查插件数据目录' end
    return true
end

function prefs.route(s, mode, withoutHistory)
    local base = modes[mode]
    local choice = if s.strategy == 'unified' then s.common elseif s.strategy == 'custom' then s.custom[mode] else nil
    choice = choice or base
    local budget = s.budgets[mode] or base
    local enabled = s.history and mode ~= 'light' and not withoutHistory
    return {model=choice.model, effort=choice.effort, label=base.label,
        messages=if enabled then budget.messages else 0, chars=if enabled then budget.chars else 0}
end

-- Only allow selectors actually advertised by the same CLI used for rewriting.
function prefs.catalog(data)
    if type(data) ~= 'table' or type(data.models) ~= 'table' then return nil end
    local list, byId = {}, {}
    for _, row in ipairs(data.models) do
        if type(row) ~= 'table' or type(row.provider) ~= 'string' or type(row.id) ~= 'string' then continue end
        local selector = row.provider .. '/' .. row.id
        if not validModel(selector) or row.selector ~= selector or byId[selector] then continue end
        local efforts = {'auto'}
        if type(row.thinking) == 'table' then
            for _, effort in ipairs(row.thinking) do
                if levels[effort] and not table.find(efforts, effort) then table.insert(efforts, effort) end
            end
        end
        local item = {id=selector, provider=row.provider, efforts=efforts}
        byId[selector] = item
        table.insert(list, item)
    end
    if #list == 0 then return nil end
    table.sort(list, function(a,b) return a.id < b.id end)
    return {list=list, byId=byId}
end

function prefs.resolve(route, current, catalog)
    local follow = route.model == 'follow'
    local id = if follow then current else route.model
    local entry = catalog.byId[id]
    if not entry then
        return nil, if follow then '无法精确跟随当前模型，请在设置中选择固定模型' else `OMP 目录中没有 {id}，请刷新或重新选择模型`
    end
    if not table.find(entry.efforts, route.effort) then return nil, '该模型不支持当前推理强度，请重新选择' end
    local resolved = table.clone(route)
    resolved.model, resolved.provider = entry.id, entry.provider
    return resolved
end

return prefs
