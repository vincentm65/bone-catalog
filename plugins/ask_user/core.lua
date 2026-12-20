local TOOL = "ask_user"
local KIND = "ask_form"
local TYPES = { "single_select", "multi_select", "text_input", "confirm", "number", "date" }
local ANSWER_FIELDS = { "value", "values", "label", "labels", "index", "custom", "skipped" }

local function known_type(t)
  for _, name in ipairs(TYPES) do
    if t == name then
      return true
    end
  end
  return false
end

local function spec(q)
  local options = type(q.options) == "table" and q.options or {}
  local kind = known_type(q.type) and q.type or (#options > 0 and "single_select" or "text_input")
  return {
    text = q.question,
    type = kind,
    options = options,
    default = q.default,
    optional = q.optional == true,
    placeholder = type(q.placeholder) == "string" and q.placeholder or nil,
    min = tonumber(q.min),
    max = tonumber(q.max),
  }
end

local function said(a)
  if a.skipped then
    return "(skipped)"
  end
  local s = a.labels or a.values or a.label
  if s == nil then
    s = a.value
  end
  if type(s) == "table" then
    s = table.concat(s, ", ")
  end
  return tostring(s)
end

local function shown(answers, cancelled)
  local out = {}
  for _, a in ipairs(answers) do
    out[#out + 1] = tostring(a.question) .. " → " .. said(a)
  end
  if cancelled then
    out[#out + 1] = "cancelled"
  end
  return table.concat(out, "\n")
end

local option_schema = {
  anyOf = {
    { type = "string" },
    {
      type = "object",
      properties = {
        label = { type = "string" },
        value = { type = "string" },
        description = { type = "string" },
        preview = { type = "string", description = "Markdown shown beside the options while this one is selected: code, a diff, a sketch." },
        recommended = { type = "boolean", description = "The option you suggest; the form starts on it." },
      },
      required = { "label" },
    },
  },
}

local CANVAS = package.searchpath("canvas", package.path) ~= nil
if CANVAS then
  option_schema.anyOf[2].properties.visual = {
    type = "object",
    description = "A canvas view drawn as this option's preview, display only: a node such as "
      .. "{chart: 'bar', items: [...]}, or {view, state, computed} as in the canvas tool. "
      .. "It replaces the Markdown preview, which stays as the fallback.",
  }
end

bone.tool.register({
  name = TOOL,
  description = "Ask the user one or more questions in a single form and return the answers. "
    .. "The user answers them one at a time, then checks every answer on a review screen and sends them together. "
    .. "For choices the user can always type their own answer instead. "
    .. "Mark the option you suggest with recommended, give a default where one is likely, "
    .. "and add a preview to options that are easier to judge when seen."
    .. (CANVAS and " Give an option a visual (a canvas view: chart, table, drawing) when a picture explains it best." or ""),
  parameters = {
    type = "object",
    properties = {
      questions = {
        type = "array",
        minItems = 1,
        items = {
          type = "object",
          properties = {
            question = { type = "string" },
            type = { type = "string", enum = TYPES },
            options = { type = "array", items = option_schema },
            default = {
              description = "The starting answer: an option's value or label (a list for multi_select), "
                .. "true or false for confirm, a number, a YYYY-MM-DD date, or text.",
              anyOf = {
                { type = "string" },
                { type = "number" },
                { type = "boolean" },
                { type = "array", items = { type = "string" } },
              },
            },
            optional = { type = "boolean", description = "The user may leave it empty." },
            placeholder = { type = "string" },
            min = { type = "number", description = "For number: the lowest allowed." },
            max = { type = "number", description = "For number: the highest allowed." },
          },
          required = { "question" },
        },
      },
    },
    required = { "questions" },
  },
  needs_approval = false,
  display = { summary = "asked the user", running = "asking the user" },
  run = function(args)
    if type(args.questions) ~= "table" or #args.questions == 0 then
      return nil, "questions must contain at least one question"
    end
    local questions = {}
    for i, q in ipairs(args.questions) do
      if type(q) ~= "table" or type(q.question) ~= "string" then
        return nil, "question " .. tostring(i) .. " must have question text"
      end
      questions[i] = spec(q)
    end
    local reply = bone.ask({ kind = KIND, questions = questions })
    if type(reply) ~= "table" or type(reply.answers) ~= "table" then
      return { cancelled = true, answers = bone.json.decode("[]") }, nil, { display = shown({}, true) }
    end
    local answers = {}
    for i, q in ipairs(questions) do
      local got = type(reply.answers[i]) == "table" and reply.answers[i] or { skipped = true }
      local entry = { question = q.text, type = q.type }
      for _, k in ipairs(ANSWER_FIELDS) do
        entry[k] = got[k]
      end
      answers[i] = entry
    end
    return { cancelled = false, answers = answers }, nil, { display = shown(answers, false) }
  end,
})
