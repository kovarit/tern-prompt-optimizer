local history = {}

-- Do not inspect other panes, terminal cells, tool metadata or a streaming reply.
-- The bundled runtime/core.ts applies the topic boundary and character budget.
function history.read(cx, target, route, resets)
    if not target or route.messages == 0 then return end
    local draft = target.text:lower():gsub('^%s+', '')
    for _, term in ipairs(resets) do
        if draft:sub(1, #term) == term then return end
    end
    -- Keep one look-behind row to detect a full window, plus a possible streaming tail.
    local ok, rows = pcall(function() return cx.agents:transcript(target.pane, {last = route.messages + 2}) end)
    if not ok or type(rows) ~= 'table' then return nil, true end
    local info = cx.session:pane(target.pane)
    local out, bytes, incomplete = {}, 0, false
    for i = #rows, 1, -1 do
        local row = rows[i]
        if row.role == 'user' or (row.role == 'assistant' and not (info and info.busy and i == #rows)) then
            if type(row.text) == 'string' and row.text ~= '' then
                if #out == route.messages then incomplete = true; break end
                -- Bound local IPC even for unusually large pasted logs.
                bytes += #row.text
                if bytes > 524288 or #row.text > 262144 then incomplete = true; break end
                table.insert(out, 1, {role = row.role, text = row.text})
            end
        end
    end
    return if #out > 0 then out else nil, incomplete
end

return history
