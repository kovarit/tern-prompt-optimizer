local draft = {}

-- A TSP edit counts UTF-16 code units, not Luau's bytes or Unicode scalars.
local function units(s)
    local n = 0
    for _, code in utf8.codes(s) do n += if code > 0xffff then 2 else 1 end
    return n
end

-- Only a chat composer's input is a target. Never type into a terminal, picker or shell.
function draft.read(cx, pane)
    local doc = cx.session:surface(pane, {root = "dock", nodes = 500, depth = 20})
    if not doc or not doc.main or not doc.surface then return nil end
    -- OMP itself uses inline mode. Reject a retained surface after its program has exited.
    if doc.surface.mode == "inline" then
        local block = cx.session:read(pane, {lines = 1, scrollback = false})
        if not block or not block.surface then return nil end
    end
    local input, blocked, model
    local function walk(node, composer, line)
        local p = node.p or {}
        if p.hidden then return end
        if node.more then blocked = true; return end
        local role = p.role or ""
        if p.composerPart == "model" or role == "omp.composer.model" or role == "omp.status.model" then
            -- ACP uses plain text, OMP emits a styled statusLineModel span.
            model = p.text
            for _, child in ipairs(node.c or {}) do
                local props = child.p or {}
                if child.k == "text" then
                    if props.text then model = props.text; break end
                    if props.spans then
                        local parts = {}
                        for _, span in ipairs(props.spans) do table.insert(parts, span.t or "") end
                        model = table.concat(parts)
                        break
                    end
                end
            end
        end
        if p.composerPart == "composer" or role == "omp.editor" then
            composer = true
            if p.folded or role:match("^omp%.editor%.") then blocked = true end
        end
        if composer and (p.composerPart == "attachments" or role == "omp.composer.chips") and node.c and #node.c > 0 then
            blocked = true
        end
        if composer and role == "omp.composer.line" then line = true end
        if line and node.k == "editor" then
            if input or p.readonly or p.disabled or p.sendable ~= true or (p.decor and #p.decor > 0) then
                blocked = true
            else
                input = {pane = pane, sf = doc.surface.id, id = node.id, text = p.text or ""}
            end
        end
        for _, child in ipairs(node.c or {}) do walk(child, composer, line) end
    end
    walk(doc.main, false, false)
    if blocked then return nil, "草稿含附件、特殊标记或不可编辑，请先用纯文本" end
    if input then input.model = model end
    return input
end

function draft.matches(cx, target, expected)
    if cx.session:focused() ~= target.pane then return false end
    local live = draft.read(cx, target.pane)
    return live and live.sf == target.sf and live.id == target.id and live.model == target.model and live.text == expected
end

function draft.replace(cx, target, expected, replacement)
    if not draft.matches(cx, target, expected) then return false end
    local len = units(expected)
    cx.session:event(target.pane, {
        ev = "edit", sf = target.sf, id = target.id, from = 0, to = len,
        text = replacement, cursor = units(replacement), len = len,
    })
    return true
end

return draft
