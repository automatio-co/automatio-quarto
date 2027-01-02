-- Automatio for Quarto: put a page screenshot, web search results or a researched answer in a document.
-- Every result is saved in the folder `automatio-results` next to the document. The next render reads
-- it from there, so it costs nothing and needs no key.

local API = "https://automatio.ai/api/v1"
local KEYS = "https://automatio.ai/integrations?tab=api-keys"
local FOLDER = "automatio-results"
local WAIT = tonumber(os.getenv("AUTOMATIO_WAIT_SECONDS") or "") or 600

local path = pandoc.path

-- Quarto replaces `error` by a function that only writes to the log; `assert` still stops.
local function stop(message)
  assert(false, { message = message })
end

local function text(value)
  return value and pandoc.utils.stringify(value) or ""
end

local function read_file(name)
  local file = io.open(name, "rb")
  if not file then return nil end
  local content = file:read("a")
  file:close()
  return content
end

local function write_file(name, content)
  local file = assert(io.open(name, "wb"), "cannot write " .. name)
  file:write(content)
  file:close()
end

local function sleep(seconds)
  if pandoc.system.os == "mingw32" then
    pandoc.pipe("ping", { "-n", tostring(seconds + 1), "127.0.0.1" }, "")
  else
    pandoc.pipe("sleep", { tostring(seconds) }, "")
  end
end

-- curl reads the key from standard input, so it is never in the list of running programs.
local function curl(lines)
  local ok, out = pcall(pandoc.pipe, "curl", { "--config", "-" }, table.concat(lines, "\n") .. "\n")
  if not ok then stop("could not reach Automatio (is curl installed?)") end
  return out
end

local function quoted(value)
  return '"' .. value:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\r", "\\r"):gsub("\t", "\\t") .. '"'
end

local function request(method, route, body)
  local key = (os.getenv("AUTOMATIO_API_KEY") or ""):gsub("%s", "")
  if key == "" then
    stop("set the environment variable AUTOMATIO_API_KEY. Make a key at " .. KEYS)
  end
  local lines = {
    "silent",
    "show-error",
    "max-time = 180",
    "request = " .. method,
    "url = " .. quoted(API .. route),
    "header = " .. quoted("Authorization: Bearer " .. key),
    'write-out = "\\n%{http_code}"',
  }
  if body then
    lines[#lines + 1] = 'header = "Content-Type: application/json"'
    lines[#lines + 1] = "data-raw = " .. quoted(pandoc.json.encode(body))
  end
  local out = curl(lines)
  local answer, status = out:match("^(.*)\n(%d+)%s*$")
  local ok, data = pcall(pandoc.json.decode, answer or "", false)
  if not ok or type(data) ~= "table" then data = {} end
  status = tonumber(status) or 0
  if status < 200 or status > 299 or data.success == false then
    local fix = type(data.remedy) == "table" and data.remedy.action
    stop((data.error or ("the service answered " .. status)) .. (fix and (" " .. fix) or ""))
  end
  return data
end

local function web_tool(name, body)
  return request("POST", "/tools/" .. name, body).data or {}
end

-- One small file per question. It also remembers a running task, so a render that was
-- stopped goes on with that task and does not start a second one.
local function saved(kind, subject, options, make)
  local id = kind .. "-" .. pandoc.utils.sha1(table.concat({ kind, subject, options }, "\n")):sub(1, 12)
  local base = path.join({ path.directory(quarto.doc.input_file), FOLDER })
  local file = path.join({ base, id .. ".json" })
  local content = read_file(file)
  local ok, record = pcall(pandoc.json.decode, content or "", false)
  if not ok or type(record) ~= "table" then record = nil end
  if record and record.done and not os.getenv("AUTOMATIO_REFRESH") then return record, id end
  if not record or record.done then
    record = { kind = kind, subject = subject, date = os.date("!%Y-%m-%d"), done = false }
  end
  local function save()
    pandoc.system.make_directory(base, true)
    write_file(file, pandoc.json.encode(record))
  end
  make(record, save, base, id)
  record.done = true
  save()
  return record, id
end

local function screenshot(url, kwargs)
  local body = { url = url }
  local options = {}
  for _, name in ipairs({ "device", "width", "height", "full-page", "dark" }) do
    options[#options + 1] = name .. "=" .. text(kwargs[name])
  end
  if text(kwargs.device) ~= "" then body.device = text(kwargs.device) end
  local width, height = tonumber(text(kwargs.width)), tonumber(text(kwargs.height))
  if width or height then body.viewport = { width = width or 1280, height = height or 800 } end
  if text(kwargs["full-page"]) == "true" then body.fullPage = true end
  if text(kwargs.dark) == "true" then body.darkMode = true end
  local record = saved("screenshot", url, table.concat(options, " "), function(record, _, base, id)
    local shot = web_tool("web_screenshot", body)
    if not shot.screenshotUrl then stop("no picture came back for " .. url) end
    pandoc.system.make_directory(base, true)
    local picture = curl({ "silent", "show-error", "fail", "location", "max-time = 120", "url = " .. quoted(shot.screenshotUrl) })
    local jpeg = picture:sub(1, 2) == "\255\216"
    record.file = id .. (jpeg and ".jpg" or ".png")
    write_file(path.join({ base, record.file }), picture)
  end)
  local caption = text(kwargs.caption)
  local alt = text(kwargs.alt)
  if alt == "" then alt = caption ~= "" and caption or ("Screenshot of " .. url) end
  return pandoc.Image(caption ~= "" and caption or "", FOLDER .. "/" .. record.file, "", { ["fig-alt"] = alt }), caption
end

local function search(query, kwargs)
  local limit = tonumber(text(kwargs.limit)) or 5
  local record = saved("search", query, text(kwargs.country) .. " " .. text(kwargs.language), function(record)
    local found = web_tool("web_search", {
      query = query,
      country = text(kwargs.country) ~= "" and text(kwargs.country) or nil,
      language = text(kwargs.language) ~= "" and text(kwargs.language) or nil,
    })
    record.results = {}
    for _, result in ipairs(found.results or {}) do
      record.results[#record.results + 1] = { title = result.title, url = result.url, description = result.description }
    end
  end)
  local items = {}
  for index, result in ipairs(record.results) do
    if index > limit then break end
    local address = result.url or ""
    local item = address:match("^https?://") and pandoc.Link(result.title or address, address) or pandoc.Str(result.title or address)
    local line = pandoc.Inlines({ item })
    if result.description and result.description ~= "" then
      line:extend({ pandoc.LineBreak(), pandoc.Str(result.description) })
    end
    items[#items + 1] = pandoc.Blocks({ pandoc.Plain(line) })
  end
  if #items == 0 then return pandoc.Blocks({ pandoc.Para({ pandoc.Str("Nothing found for " .. query .. ".") }) }), record end
  return pandoc.Blocks({ pandoc.BulletList(items) }), record
end

-- An agent can begin with a remark about its work. A line === TEXT === separates that from the answer.
local function text_only(answer)
  local before, after = {}, nil
  for line in (answer:gsub("\r\n", "\n") .. "\n"):gmatch("(.-)\n") do
    if after then
      after[#after + 1] = line
    elseif line:upper():match("^[%s%*`]*===+%s*TEXT%s*===+[%s%*`]*$") then
      after = {}
    else
      before[#before + 1] = line
    end
  end
  local rest = after and table.concat(after, "\n") or ""
  return rest:match("%S") and rest or table.concat(before, "\n")
end

local function ask(question, kwargs)
  local record = saved("ask", question, text(kwargs.model), function(record, save)
    if not record.job then
      record.request = record.request
        or ("quarto-" .. pandoc.utils.sha1(question .. os.time() .. tostring({}) .. os.clock()):sub(1, 32))
      save()
      record.job = request("POST", "/agent", {
        goal = question .. "\n\nAnswer in Markdown for a document. Start with the answer. Name the sources you used with their links. "
          .. "Write a line that holds only === TEXT === directly before the answer: what stands above it is not used.",
        idempotencyKey = record.request,
        model = text(kwargs.model) ~= "" and text(kwargs.model) or nil,
      }).jobId
      save()
      quarto.log.output("Automatio is working on: " .. question)
    end
    local started = os.time()
    while true do
      local task = request("GET", "/agent/" .. record.job)
      if task.status == "completed" then
        if type(task.resultWithheld) == "string" then
          stop("the answer uses private Google data and is only in your chats at https://automatio.ai")
        end
        record.answer = text_only(task.result or "")
        record.unfinished = type(task.stoppedEarly) == "string" and task.stoppedEarly or nil
        return
      elseif task.status == "awaiting_input" then
        stop("the agent has a question for you. Answer it in your chats at https://automatio.ai and render again")
      elseif task.status ~= "running" then
        record.job, record.request = nil, nil
        save()
        stop("the task " .. tostring(task.status) .. ". Render again to start a new one")
      elseif os.time() - started > WAIT then
        stop("the task is still running. Render again later to pick up its answer")
      end
      sleep(4)
    end
  end)
  -- The answer comes from outside: no raw HTML or TeX, and its headings stay out of your outline.
  local answer = pandoc.read(record.answer, "markdown-raw_html-raw_tex-raw_attribute-native_divs-native_spans-yaml_metadata_block").blocks
  answer = answer:walk({
    Header = function(header) return pandoc.Para({ pandoc.Strong(header.content) }) end,
    Div = function(div) return div.content end,
  })
  if record.unfinished then
    quarto.log.warning("Automatio: the answer is not finished (" .. record.unfinished .. "): " .. question)
    answer:insert(pandoc.Para({ pandoc.Strong("This answer is not finished (" .. record.unfinished:gsub("_", " ") .. ").") }))
  end
  if text(kwargs.note) ~= "false" then
    answer:insert(pandoc.Para({ pandoc.Emph("Written by an AI agent (Automatio) on " .. record.date .. ".") }))
  end
  return answer, record
end

local function shown(context, blocks)
  if context == "inline" then return pandoc.utils.blocks_to_inlines(blocks) end
  if context == "text" then return pandoc.utils.stringify(blocks) end
  return pandoc.Blocks({ pandoc.Div(blocks, { class = "automatio" }) })
end

return {
  ["automatio"] = function(args, kwargs, _, _, context)
    local kind = text(args[1])
    local words = {}
    for index = 2, #args do words[#words + 1] = text(args[index]) end
    local subject = table.concat(words, " ")
    local ok, result = pcall(function()
      if subject == "" then
        stop("write {{< automatio ask \"question\" >}}, {{< automatio search \"words\" >}} or {{< automatio screenshot https://address >}}")
      end
      if kind == "screenshot" then
        local image, caption = screenshot(subject, kwargs)
        if context == "text" then return image.src end
        if context == "inline" then return pandoc.Inlines({ image }) end
        if caption ~= "" then return pandoc.Blocks({ pandoc.Figure({ pandoc.Plain({ image }) }, { long = { pandoc.Plain(caption) } }) }) end
        return pandoc.Blocks({ pandoc.Para({ image }) })
      elseif kind == "search" then
        return shown(context, (search(subject, kwargs)))
      elseif kind == "ask" then
        return shown(context, (ask(subject, kwargs)))
      end
      stop('unknown word "' .. kind .. '", use ask, search or screenshot')
    end)
    if ok then return result end
    -- Seen in the document as well as in the log, so it is not published by mistake.
    local message = type(result) == "table" and result.message or tostring(result)
    quarto.log.warning("Automatio: " .. message)
    return shown(context, pandoc.Blocks({ pandoc.Para({ pandoc.Strong("?automatio: " .. message) }) }))
  end,
}
