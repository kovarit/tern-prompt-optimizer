local prefs = require('./preferences')
local version = tern.fs.read('plugin.toml'):match('version%s*=%s*"([^"]+)"')
local actions = {
    {id = 'auto', label = '智能'}, {id = 'light', label = '润色'},
    {id = 'engineering', label = '工程'}, {id = 'deep', label = '深度'},
}

-- The card formatter is synchronous and cached. No filesystem, model or pane queries here.
return function(config, canUndo, busy)
    local view = {text = busy or '优化提示词', tone = 'accent', command = 'plugin.prompt-optimizer.rewrite'}
    if busy then
        view.card = {{text = busy, tone = 'accent'}, {text = '不会自动提交聊天', tone = 'muted'}}
        return view
    end
    local rows = {}
    if config then
        local route = prefs.route(config, config.default, false)
        local source = if route.model == 'follow' then '跟随当前聊天' else route.model
        local history = if route.messages > 0 then `最多 {route.messages} 条 · {route.chars} 字符` else '不附历史'
        table.insert(rows, {id = 'default', text = '默认 · ' .. route.label, label = '单击底栏执行', heading = true})
        table.insert(rows, {id = 'model', text = source .. ' · ' .. prefs.level(route.effort)})
        table.insert(rows, {label = '上下文', text = history, tone = if route.messages > 0 then 'ok' else 'muted'})
        table.insert(rows, {text = '立即优化', label = '仅本次', heading = true})
        table.insert(rows, {id = 'mode', tabs = true, actions = actions})
        local tools = {{id = 'solo', label = '仅草稿'}, {id = 'manual', label = '选区 / 输入'}}
        if canUndo then table.insert(tools, {id = 'undo', label = '撤回优化'}) end
        table.insert(rows, {id = 'tools', text = '工具', actions = tools})
    else
        table.insert(rows, {text = '设置读取失败，已暂停优化', tone = 'error'})
    end
    table.insert(rows, {id = 'manage', text = 'v' .. version, tone = 'muted', actions = {
        {id = 'settings', label = '插件设置'}, {id = 'help', label = '使用说明'},
    }})
    view.card = rows
    return view
end
