local draft = {}

-- A TSP edit counts UTF-16 code units, not Luau's bytes or Unicode scalars.
local function units(s)
    local n = 0
    for _, code in utf8.codes(s) do n += if code > 0xffff then 2 else 1 end
    return n
end

-- Check all text, including blank regions omitted from a single-region request.
local function unsupported(text)
    return text:find(utf8.char(0xfffc), 1, true) or text:find("[%z\1-\8\11\12\14-\31\127]")
end

-- Only completed image cards have both a stable identity and a content blob.
local function picture(card)
    local p = card.p or {}
    if card.k ~= "card" or p.role ~= "omp.composer.chip" or p.kind ~= "image" or not card.id then return end
    for _, child in ipairs(card.c or {}) do
        local blob = child.k == "image" and child.p and child.p.blob
        if type(blob) == "string" and blob ~= "" then return {id = card.id, blob = blob} end
    end
end

-- OMP owns the decorated UTF-16 ranges. A text edit across one deletes its image.
-- ACP instead keeps images entirely outside the text field.
local function sections(input, text, decor)
    local images = input.images
    if not decor or #decor == 0 then
        if #images > 0 and input.sf ~= "acp" then return end
        return {text}
    end
    if #decor ~= #images then return end
    local parts, offset, start, first = {}, 0, 1, nil
    for byte, code in utf8.codes(text) do
        local i = #parts + 1
        local d, image = decor[i], images[i]
        if not d then break end
        if offset == d.from then
            if not d.atom or not d.richAtom or d.richAtom.type ~= "image" or d.blob ~= image.blob then return end
            first = byte
        end
        offset += if code > 0xffff then 2 else 1
        if offset == d.to then
            if not first then return end
            local nextByte = utf8.offset(text, 2, byte)
            parts[i] = text:sub(start, first - 1)
            image.label = text:sub(first, nextByte - 1)
            image.from, image.to = d.from, d.to
            start, first = nextByte, nil
        end
    end
    if #parts ~= #images then return end
    parts[#parts + 1] = text:sub(start)
    return parts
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
    local input, blocked, model, editor
    local images = {}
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
        if composer and (p.composerPart == "attachments" or role == "omp.composer.chips") then
            for _, card in ipairs(node.c or {}) do
                local image = picture(card)
                if not image then blocked = true; return end
                table.insert(images, image)
            end
        end
        if composer and role == "omp.composer.line" then line = true end
        if line and node.k == "editor" then
            if input or p.readonly or p.disabled or p.sendable ~= true then
                blocked = true
            else
                editor = p
                input = {pane = pane, sf = doc.surface.id, id = node.id, images = images}
            end
        end
        for _, child in ipairs(node.c or {}) do walk(child, composer, line) end
    end
    walk(doc.main, false, false)
    if blocked then return nil, "附件尚未就绪、含特殊标记或输入框不可编辑，已保留原稿" end
    if not input then
        if #images > 0 then return nil, "无法定位图片所在的输入框" end
        return nil
    end
    input.model = model
    input.raw = editor.text or ""
    if unsupported(input.raw) then return nil, "草稿含控制字符或特殊标记，已保留原稿" end
    local parts = sections(input, input.raw, editor.decor)
    if not parts then
        return nil, "无法安全保留附件或特殊标记，已保留原稿"
    end
    input.parts = parts
    -- Only split the model output when several nonblank regions need editing.
    for i, part in ipairs(parts) do
        if part:find("%S") then
            if input.single then input.single = nil; break end
            input.single = i
        end
    end
    input.text = if input.single then parts[input.single] else table.concat(parts, "\n")
    return input
end

function draft.same(live, target, expected)
    if not live or live.sf ~= target.sf or live.id ~= target.id or live.model ~= target.model
        or #live.images ~= #target.images or #live.parts ~= #expected then return false end
    for i, image in ipairs(target.images) do
        local now = live.images[i]
        if now.id ~= image.id or now.blob ~= image.blob or now.label ~= image.label then return false end
    end
    for i, part in ipairs(expected) do
        if live.parts[i] ~= part then return false end
    end
    return true
end

function draft.matches(cx, target, expected)
    return cx.session:focused() == target.pane and draft.same(draft.read(cx, target.pane), target, expected)
end

-- Validate every segment before issuing the first edit. No model-provided offsets or image tokens.
function draft.result(target, answer)
    local result
    if target.single then
        result = table.clone(target.parts)
        result[target.single] = answer
    else
        local ok, values = pcall(tern.json.decode, answer)
        if not ok or type(values) ~= "table" or #values ~= #target.parts then return end
        result = values
    end
    for i, old in ipairs(target.parts) do
        local part = result[i]
        if type(part) ~= "string" or unsupported(part) then return end
        if old:find("%S") then
            if not part:find("%S") then return end
            -- Only an inline image owns the whitespace directly beside it.
            if i > 1 then part = old:match("^%s*") .. part:gsub("^%s+", "") end
            if i < #target.parts then part = part:match("^(.*%S)") .. old:match("^.*%S(%s*)$") end
            result[i] = part
        elseif part:find("%S") then return
        else result[i] = old end
    end
    return result
end

function draft.replace(cx, target, expected, index, replacement)
    if cx.session:focused() ~= target.pane then return false end
    local live = draft.read(cx, target.pane)
    if not draft.same(live, target, expected) then return false end
    local len = units(live.raw)
    local from = if index == 1 then 0 else live.images[index - 1].to
    local to = if index == #expected then len else live.images[index].from
    cx.session:event(target.pane, {
        ev = "edit", sf = target.sf, id = target.id, from = from, to = to,
        text = replacement, cursor = from + units(replacement), len = len,
    })
    return true
end

return draft
