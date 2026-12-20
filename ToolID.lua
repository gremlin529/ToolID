-- VECTRIC LUA SCRIPT
--[[
  ToolID gadget for VCarve Pro 12.5

  Shows how many toolpaths are in the job (all sheets) and how many distinct
  tools they use, then offers to give every distinct tool a unique tool number.

  Rules for renumbering:
    * Two toolpaths use "the same tool" when the tool name, type and geometry
      (diameter, V-bit angle, tip radius) match.
    * A tool that already has a number no other tool uses keeps it.
    * A tool with no number (0 or less), or one that shares its number with a
      different tool, gets the lowest positive number not used by any other tool.
    * When two different tools share a number, the one that appears first in
      the toolpath list keeps it.

  Files (keep together in the gadget folder):
    ToolID.lua         this script
    ToolID.htm         the dialog page
    Done.htm           confirmation shown after numbers are assigned
    MeasureScreen.htm  one-off screen/DPI measurement on first run

  Releasing: run MakeRelease.ps1 from this folder (see Release.config.json).
  It builds release\ToolID.vgadget with the version stamped inside the gadget
  only; file names and saved settings never carry a version.
]]

local GADGET_TITLE = "Tool ID"
-- Version shown in the gadget. MakeRelease.ps1 stamps both of these in the
-- released copy; only change the version when Gremlin says to (e.g. "1.12" is fine).
G_version = "1.0"
G_subVersion = ""

local function VersionText()
  local v = "v" .. tostring(G_version)
  if G_subVersion ~= nil and G_subVersion ~= "" then v = v .. " " .. tostring(G_subVersion) end
  return v
end

-- state shared between main() and the dialog button callback
local g_scan = nil

-------------------------------------------------------------------------------
-- helpers
-------------------------------------------------------------------------------

local function HtmlEscape(s)
  s = tostring(s or "")
  s = s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;")
  return s
end

local function UuidString(raw_id)
  if raw_id == nil then return "" end
  local ok, str = pcall(function()
    local u = luaUUID()
    u:SetId(raw_id)
    return u:AsString()
  end)
  if ok and str then return str end
  return tostring(raw_id)
end

local function Round(v, places)
  local m = 10 ^ (places or 3)
  return math.floor((tonumber(v) or 0) * m + 0.5) / m
end

local function ToInt(v)
  v = tonumber(v) or 0
  return math.floor(v + 0.5)
end

local function FormatNumber(v)
  local s = string.format("%.4f", tonumber(v) or 0)
  s = s:gsub("0+$", ""):gsub("%.$", "")
  return s
end

-- Key that decides whether two toolpaths use the "same" tool.
local function ToolKey(tool)
  local to_mm = tool.InMM and 1.0 or 25.4
  local angle = 0
  local tip = 0
  pcall(function() angle = tool.VBit_Angle or 0 end)
  pcall(function() tip = tool.Tip_Radius or 0 end)
  return table.concat({
    tostring(tool.Name or ""),
    tostring(tool.ToolType or ""),
    tostring(Round((tool.ToolDia or 0) * to_mm, 3)),
    tostring(Round(angle, 3)),
    tostring(Round(tip * to_mm, 3)),
  }, "|")
end

local function SheetNameMap(job)
  local names = {}
  pcall(function()
    local sm = job.SheetManager
    for id in sm:GetSheetIds() do
      names[UuidString(id)] = sm:GetSheetName(id)
    end
  end)
  return names
end

local function SideNameMap(job)
  local names = {}
  pcall(function()
    if job:IsDoubleSided() then
      local sides = job:GetSideList()
      local pos = sides:GetHeadPosition()
      while pos ~= nil do
        local id
        id, pos = sides:GetNext(pos)
        names[UuidString(id)] = job:GetSideName(id)
      end
    end
  end)
  return names
end

-------------------------------------------------------------------------------
-- scan the job
-------------------------------------------------------------------------------

local function ScanJob(job)
  local scan = {
    toolpath_count = 0,
    tools = {},          -- list in order of first appearance
    sheet_counts = {},   -- sheet name -> toolpath count
    sheet_order = {},
  }
  local by_key = {}
  local sheet_names = SheetNameMap(job)
  local side_names = SideNameMap(job)

  local tpm = ToolpathManager()
  local pos = tpm:GetHeadPosition()
  local order = 0
  while pos ~= nil do
    local toolpath
    toolpath, pos = tpm:GetNext(pos)
    if toolpath ~= nil then
      order = order + 1
      scan.toolpath_count = scan.toolpath_count + 1

      local sheet_name = sheet_names[UuidString(toolpath.SheetId)] or "Sheet"
      local side_name = nil
      pcall(function() side_name = side_names[UuidString(toolpath.SideId)] end)
      if side_name then sheet_name = sheet_name .. " (" .. side_name .. ")" end

      if scan.sheet_counts[sheet_name] == nil then
        scan.sheet_counts[sheet_name] = 0
        table.insert(scan.sheet_order, sheet_name)
      end
      scan.sheet_counts[sheet_name] = scan.sheet_counts[sheet_name] + 1

      local tool = toolpath.Tool
      local key = ToolKey(tool)
      local entry = by_key[key]
      if entry == nil then
        entry = {
          key = key,
          name = tool.Name or "",
          type_text = tool.ToolTypeText or "",
          dia = tool.ToolDia or 0,
          units = tool.InMM and "mm" or "in",
          first_order = order,
          toolpaths = {},       -- { id = string, name = string, number = int }
          number_counts = {},   -- number -> count of toolpaths using it
          sheets = {},
          sheet_list = {},
          new_number = nil,
        }
        by_key[key] = entry
        table.insert(scan.tools, entry)
      end

      local number = ToInt(tool.ToolNumber)
      table.insert(entry.toolpaths, {
        id = UuidString(toolpath.Id),
        name = toolpath.Name or "",
        number = number,
      })
      entry.number_counts[number] = (entry.number_counts[number] or 0) + 1
      if not entry.sheets[sheet_name] then
        entry.sheets[sheet_name] = true
        table.insert(entry.sheet_list, sheet_name)
      end
    end
  end

  return scan
end

-- Numbers used by a tool, most-used first (ties: lower number first). Ignores <= 0.
local function PreferredNumbers(entry)
  local list = {}
  for n, c in pairs(entry.number_counts) do
    if n > 0 then table.insert(list, { n = n, c = c }) end
  end
  table.sort(list, function(a, b)
    if a.c ~= b.c then return a.c > b.c end
    return a.n < b.n
  end)
  local out = {}
  for _, v in ipairs(list) do table.insert(out, v.n) end
  return out
end

-- Work out the final number for every distinct tool.
local function PlanNumbers(scan)
  -- which distinct tools use each number
  local users = {}
  for _, entry in ipairs(scan.tools) do
    for n, _ in pairs(entry.number_counts) do
      if n > 0 then
        users[n] = users[n] or {}
        table.insert(users[n], entry)
      end
    end
  end

  local claimed = {}
  for _, entry in ipairs(scan.tools) do entry.new_number = nil end

  -- pass 1: a tool keeps a number that no other tool uses
  for _, entry in ipairs(scan.tools) do
    for _, n in ipairs(PreferredNumbers(entry)) do
      if not claimed[n] and #users[n] == 1 then
        entry.new_number = n
        claimed[n] = entry
        break
      end
    end
  end

  -- pass 2: shared numbers go to the tool that appears first in the list
  for _, entry in ipairs(scan.tools) do
    if entry.new_number == nil then
      for _, n in ipairs(PreferredNumbers(entry)) do
        if not claimed[n] then
          entry.new_number = n
          claimed[n] = entry
          break
        end
      end
    end
  end

  -- pass 3: everything else gets the lowest free number
  local next_free = 1
  for _, entry in ipairs(scan.tools) do
    if entry.new_number == nil then
      while claimed[next_free] do next_free = next_free + 1 end
      entry.new_number = next_free
      claimed[next_free] = entry
    end
  end

  -- summary
  scan.tools_needing_change = 0
  scan.toolpaths_needing_change = 0
  for _, entry in ipairs(scan.tools) do
    local changed = false
    for _, tp in ipairs(entry.toolpaths) do
      if tp.number ~= entry.new_number then
        changed = true
        scan.toolpaths_needing_change = scan.toolpaths_needing_change + 1
      end
    end
    entry.needs_change = changed
    if changed then scan.tools_needing_change = scan.tools_needing_change + 1 end
  end
end

-------------------------------------------------------------------------------
-- apply
-------------------------------------------------------------------------------

local function ApplyNumbers(scan)
  local wanted = {}
  for _, entry in ipairs(scan.tools) do
    for _, tp in ipairs(entry.toolpaths) do
      wanted[tp.id] = entry.new_number
    end
  end

  local tpm = ToolpathManager()
  local changed = 0
  local failed = 0
  local pos = tpm:GetHeadPosition()
  while pos ~= nil do
    local toolpath
    toolpath, pos = tpm:GetNext(pos)
    if toolpath ~= nil then
      local n = wanted[UuidString(toolpath.Id)]
      local tool = toolpath.Tool
      if n ~= nil and ToInt(tool.ToolNumber) ~= n then
        local ok = pcall(function()
          tool.ToolNumber = n
          tool:UpdateParameters()
          tpm:ToolpathModified(toolpath)
        end)
        if ok then changed = changed + 1 else failed = failed + 1 end
      end
    end
  end
  return changed, failed
end

-------------------------------------------------------------------------------
-- window size and zoom memory
--
-- HTML_Dialog takes an OUTER window size in physical pixels and the page is
-- drawn 1:1 in physical pixels, so on a high-DPI screen an unscaled page is
-- tiny. The page therefore measures the display (resolution and DPI) and zooms
-- itself, and on close reports the size the window was left at. That is saved
-- per Windows user in %APPDATA%\ToolID-settings.txt and reused next run.
-- Deleting that file resets everything; the next run measures again.
-------------------------------------------------------------------------------

local SETTINGS_FILE = "ToolID-settings.txt"
local DESIGN_W, DESIGN_H = 900, 600    -- CSS layout size at 100% (keep in step with ToolID.htm)
local DEFAULT_W, DEFAULT_H = 960, 680  -- first run, nothing measured
local MEASURE_W, MEASURE_H = 140, 90   -- the one-off measuring blink
local SCREEN_FRACTION = 0.85           -- never open bigger than this much of the screen
local SCREEN_MARGIN = 16
local FRAME_MAX = 400                  -- sanity cap on the measured window frame

local function SettingsPath()
  local dir = os.getenv("APPDATA")
  if dir == nil or dir == "" then return nil end
  return dir .. "\\" .. SETTINGS_FILE
end

local function BelievableScreen(w, h)
  w, h = tonumber(w), tonumber(h)
  return w ~= nil and h ~= nil and w == w and h == h
     and w >= 640 and h >= 480 and w <= 30000 and h <= 30000
end

local function BelievableWindow(w, h)
  w, h = tonumber(w), tonumber(h)
  return w ~= nil and h ~= nil and w == w and h == h
     and w >= 320 and h >= 200 and w <= 30000 and h <= 30000
end

local function BelievableDpi(d)
  d = tonumber(d)
  return d ~= nil and d == d and d >= 0.5 and d <= 5
end

local function LoadSettings()
  local s = {}
  local path = SettingsPath()
  if path == nil then return s end
  pcall(function()
    local f = io.open(path, "r")
    if f == nil then return end
    for line in f:lines() do
      local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
      if k then s[k] = v end
    end
    f:close()
  end)
  local out = {}
  if BelievableScreen(s.screen_w, s.screen_h) then
    out.screen_w, out.screen_h = tonumber(s.screen_w), tonumber(s.screen_h)
  end
  if BelievableDpi(s.dpi) then out.dpi = tonumber(s.dpi) end
  if BelievableWindow(s.win_w, s.win_h) then
    out.win_w, out.win_h = tonumber(s.win_w), tonumber(s.win_h)
  end
  if BelievableDpi(s.zoom_adj) then out.zoom_adj = tonumber(s.zoom_adj) end
  return out
end

local function SaveSettings(s)
  local path = SettingsPath()
  if path == nil then return false end
  return (pcall(function()
    local lines = { "# ToolID gadget window settings - safe to delete" }
    local function put(k, v, fmt)
      if v ~= nil then table.insert(lines, k .. "=" .. string.format(fmt or "%d", v)) end
    end
    put("screen_w", s.screen_w and math.floor(s.screen_w))
    put("screen_h", s.screen_h and math.floor(s.screen_h))
    put("dpi", s.dpi, "%.3f")
    put("win_w", s.win_w and math.floor(s.win_w))
    put("win_h", s.win_h and math.floor(s.win_h))
    put("zoom_adj", s.zoom_adj, "%.2f")
    local f = assert(io.open(path, "w"))
    f:write(table.concat(lines, "\n") .. "\n")
    f:close()
  end))
end

-- "2560x1400@1.50" -> 2560, 1400, 1.5
local function ParseScreenField(text)
  if type(text) ~= "string" then return nil end
  local w, h, d = text:match("^%s*(%d+)x(%d+)@([%d%.]+)%s*$")
  if w == nil then return nil end
  w, h, d = tonumber(w), tonumber(h), tonumber(d)
  if not BelievableScreen(w, h) then return nil end
  if not BelievableDpi(d) then d = nil end
  return w, h, d
end

-- "1200x800|1180x760" -> client box now, client box at load
local function ParseWinField(text)
  if type(text) ~= "string" then return nil end
  local w, h, lw, lh = text:match("^%s*(%d+)x(%d+)|(%d+)x(%d+)%s*$")
  if w == nil then return nil end
  w, h, lw, lh = tonumber(w), tonumber(h), tonumber(lw), tonumber(lh)
  if not (BelievableWindow(w, h) and BelievableWindow(lw, lh)) then return nil end
  return w, h, lw, lh
end

-- Pure: which outer window size should this run open at?
function ToolID_WindowSize(s)
  local w, h
  if s.win_w then
    w, h = s.win_w, s.win_h
  elseif s.screen_w then
    local dpi = s.dpi or 1
    w = math.min(DESIGN_W * dpi, s.screen_w * SCREEN_FRACTION)
    h = math.min(DESIGN_H * dpi, s.screen_h * SCREEN_FRACTION)
  else
    w, h = DEFAULT_W, DEFAULT_H
  end
  if s.screen_w then
    w = math.min(w, s.screen_w - SCREEN_MARGIN)
    h = math.min(h, s.screen_h - SCREEN_MARGIN)
  end
  return math.floor(w), math.floor(h)
end

local function GadgetDir(script_path)
  local function has(dir)
    local f = io.open(dir .. "\\ToolID.htm", "r")
    if f then f:close(); return true end
    return false
  end
  if script_path and has(script_path) then return script_path end
  if script_path and has(script_path .. "\\ToolID") then return script_path .. "\\ToolID" end
  return nil
end

-- One-off measuring blink on a machine we have never sized: a tiny window that
-- reads the screen size and DPI and closes itself.
local function MeasureScreen(gadget_dir)
  local w, h, d
  pcall(function()
    local f = io.open(gadget_dir .. "\\MeasureScreen.htm", "r")
    if f == nil then return end
    f:close()
    local dlg = HTML_Dialog(false, "file:" .. gadget_dir .. "\\MeasureScreen.htm",
                            MEASURE_W, MEASURE_H, "Tool ID")
    dlg:AddTextField("Screen", "")
    dlg:ShowDialog()
    w, h, d = ParseScreenField(dlg:GetTextField("Screen"))
  end)
  return w, h, d
end

-- Read what the dialog reported and remember it (runs on Close and on the X).
local function RememberWindow(dlg, s, asked_w, asked_h)
  pcall(function()
    local sw, sh, d = ParseScreenField(dlg:GetTextField("Screen"))
    if sw then s.screen_w, s.screen_h = sw, sh end
    if d then s.dpi = d end
    local ww, wh, lw, lh = ParseWinField(dlg:GetTextField("WinSize"))
    if ww then
      -- the page reports CLIENT sizes; asked minus load-time client is this
      -- machine's window frame, so adding it back gives the outer size
      local fw, fh = asked_w - lw, asked_h - lh
      if fw >= 0 and fh >= 0 and fw <= FRAME_MAX and fh <= FRAME_MAX then
        s.win_w, s.win_h = ww + fw, wh + fh
        s.frame_w, s.frame_h = fw, fh
      end
    end
    local adj = tonumber(dlg:GetTextField("ZoomAdj"))
    if BelievableDpi(adj) then s.zoom_adj = adj end
    SaveSettings(s)
  end)
end

-------------------------------------------------------------------------------
-- dialog content (HTML fragments injected into ToolID.htm label fields)
-------------------------------------------------------------------------------

local function Pill(n, cls)
  if n == nil or n <= 0 then return '<span class="pill none">none</span>' end
  return '<span class="pill ' .. (cls or "") .. '">T' .. n .. '</span>'
end

local function CurrentNumbers(entry)
  local nums = {}
  for n, _ in pairs(entry.number_counts) do table.insert(nums, n) end
  table.sort(nums)
  return nums
end

local function SummaryHtml(scan)
  local renum_cls = scan.tools_needing_change > 0 and " warn" or " ok"
  local cards = string.format(
    '<div class="card"><div class="num">%d</div><div class="lbl">Toolpaths</div></div>' ..
    '<div class="card"><div class="num">%d</div><div class="lbl">Distinct tools</div></div>' ..
    '<div class="card%s"><div class="num">%d</div><div class="lbl">Need a new number</div></div>',
    scan.toolpath_count, #scan.tools, renum_cls, scan.tools_needing_change)
  local chips = {}
  for _, name in ipairs(scan.sheet_order) do
    table.insert(chips, string.format('<span class="chip">%s <b>%d</b></span>',
      HtmlEscape(name), scan.sheet_counts[name]))
  end
  if #chips > 0 then
    cards = cards .. '<div class="sheets"><span class="sheets-lbl">Toolpaths per sheet</span>' ..
            table.concat(chips, "") .. '</div>'
  end
  return cards
end

local function TableHtml(scan)
  if #scan.tools == 0 then
    return '<div class="empty">This job has no toolpaths yet.</div>'
  end
  local rows = {
    '<table cellspacing="0"><thead><tr>' ..
    '<th class="c-num">Number</th><th>Tool</th><th class="c-dia">Diameter</th>' ..
    '<th class="c-tp">Toolpaths</th><th class="c-sheet">Sheets</th></tr></thead><tbody>'
  }
  for _, e in ipairs(scan.tools) do
    local num_html = {}
    for _, n in ipairs(CurrentNumbers(e)) do
      table.insert(num_html, Pill(n, e.needs_change and "old" or ""))
    end
    local num_cell = table.concat(num_html, " ")
    if e.needs_change then
      num_cell = num_cell .. ' <span class="arrow">&#8594;</span> ' .. Pill(e.new_number, "new")
    end
    local names = {}
    for _, tp in ipairs(e.toolpaths) do table.insert(names, HtmlEscape(tp.name)) end
    local sheets = {}
    for _, sname in ipairs(e.sheet_list) do table.insert(sheets, HtmlEscape(sname)) end
    table.insert(rows, string.format(
      '<tr class="%s"><td class="c-num">%s</td>' ..
      '<td><div class="tname">%s</div><div class="ttype">%s</div></td>' ..
      '<td class="c-dia">%s %s</td>' ..
      '<td class="c-tp" title="%s"><span class="count">%d</span><div class="tpnames">%s</div></td>' ..
      '<td class="c-sheet">%s</td></tr>',
      e.needs_change and "chg" or "",
      num_cell,
      HtmlEscape(e.name), HtmlEscape(e.type_text),
      FormatNumber(e.dia), e.units,
      table.concat(names, ", "), #e.toolpaths, table.concat(names, ", "),
      table.concat(sheets, ", ")))
  end
  table.insert(rows, "</tbody></table>")
  return table.concat(rows, "\n")
end

local function StatusHtml(scan, prefix, kind)
  local text, cls
  if #scan.tools == 0 then
    text, cls = "Nothing to do.", "info"
  elseif scan.tools_needing_change == 0 then
    text, cls = "Every tool has a unique tool number.", "ok"
  else
    text = string.format(
      "%d tool%s on %d toolpath%s will get a new number. Highlighted rows show the change.",
      scan.tools_needing_change, scan.tools_needing_change == 1 and "" or "s",
      scan.toolpaths_needing_change, scan.toolpaths_needing_change == 1 and "" or "s")
    cls = "warn"
  end
  if prefix then text = prefix .. " " .. text end
  return '<span class="status ' .. (kind or cls) .. '">' .. text .. '</span>'
end

-------------------------------------------------------------------------------
-- apply step
--
-- The Assign button does NOT use a LuaButton callback (the first version's
-- callback didn't fire; a designated OK button is the dependable route).
-- The page sets the hidden "Action" field to "assign" and presses the hidden
-- OK button, which closes the dialog; main() then applies the numbers and
-- shows a short confirmation (Done.htm).
--
-- No toolpath recalculation is needed: the tool number only goes into the
-- post-processed file (tool change), it does not change the toolpath itself.
-------------------------------------------------------------------------------

local DONE_W, DONE_H, DONE_ROW_H, DONE_MAX_ROWS = 480, 230, 34, 8

local function DoneHtml(changes, changed, failed, remaining)
  local ok = failed == 0 and remaining == 0
  local out = {}
  table.insert(out, '<div class="icon' .. (ok and "" or " err") .. '">' ..
                    (ok and "&#10003;" or "!") .. '</div><div class="text">')
  if ok then
    table.insert(out, "<h1>Tool numbers assigned</h1>")
    table.insert(out, string.format(
      '<div class="msg">Updated %d toolpath%s. Every tool in this job now has a unique number.</div>',
      changed, changed == 1 and "" or "s"))
  else
    table.insert(out, "<h1>Some tool numbers were not updated</h1>")
    table.insert(out, string.format(
      '<div class="msg">Updated %d toolpath%s, but %d could not be changed and %d tool%s still share a number. ' ..
      'Run Tool ID again to see which.</div>',
      changed, changed == 1 and "" or "s", failed, remaining, remaining == 1 and "" or "s"))
  end
  table.insert(out, "</div>")
  if #changes > 0 then
    table.insert(out, '<div class="changes"><table cellspacing="0">')
    for _, c in ipairs(changes) do
      local olds = {}
      for _, n in ipairs(c.old) do
        table.insert(olds, '<span class="pill old">' .. (n > 0 and ("T" .. n) or "none") .. '</span>')
      end
      table.insert(out, string.format(
        '<tr><td>%s</td><td class="n">%s<span class="arrow">&#8594;</span><span class="pill">T%d</span></td></tr>',
        HtmlEscape(c.name), table.concat(olds, " "), c.new))
    end
    table.insert(out, "</table></div>")
  end
  table.insert(out, '<div class="note">Save the job to keep the new numbers.</div>')
  return table.concat(out, "")
end

local function AssignAndConfirm(gadget_dir, s)
  local changes = {}
  for _, e in ipairs(g_scan.tools) do
    if e.needs_change then
      local old = {}
      for n, _ in pairs(e.number_counts) do if n ~= e.new_number then table.insert(old, n) end end
      table.sort(old)
      table.insert(changes, { name = e.name, old = old, new = e.new_number })
    end
  end

  local changed, failed = ApplyNumbers(g_scan)
  local after = ScanJob(VectricJob())
  PlanNumbers(after)

  local dpi = (s.dpi or 1) * (s.zoom_adj or 1)
  local rows = math.min(#changes, DONE_MAX_ROWS)
  -- HTML_Dialog takes the OUTER size, so add this machine's title bar and
  -- borders (measured from the main dialog this run) on top of the content.
  local w = math.floor(DONE_W * dpi) + (s.frame_w or 16)
  local h = math.floor((DONE_H + rows * DONE_ROW_H) * dpi) + (s.frame_h or 60)
  if s.screen_w then
    w = math.min(w, s.screen_w - SCREEN_MARGIN)
    h = math.min(h, s.screen_h - SCREEN_MARGIN)
  end
  local html = DoneHtml(changes, changed, failed, after.tools_needing_change)
  local shown = pcall(function()
    local dlg = HTML_Dialog(false, "file:" .. gadget_dir .. "\\Done.htm", w, h, GADGET_TITLE)
    dlg:AddLabelField("Content", html)
    dlg:ShowDialog()
  end)
  if not shown then
    DisplayMessageBox(string.format("Tool ID: updated %d toolpath(s).", changed))
  end
end

-------------------------------------------------------------------------------
-- main
-------------------------------------------------------------------------------

function main(script_path)
  local job = VectricJob()
  if not job.Exists then
    DisplayMessageBox("No job loaded")
    return false
  end

  local gadget_dir = GadgetDir(script_path)
  if gadget_dir == nil then
    DisplayMessageBox("Tool ID: could not find ToolID.htm next to the gadget script.")
    return false
  end

  g_scan = ScanJob(job)
  PlanNumbers(g_scan)

  local s = LoadSettings()
  if s.screen_w == nil then
    local w, h, d = MeasureScreen(gadget_dir)
    if w then s.screen_w, s.screen_h, s.dpi = w, h, d end
  end

  local win_w, win_h = ToolID_WindowSize(s)
  local dialog = HTML_Dialog(false, "file:" .. gadget_dir .. "\\ToolID.htm",
                             win_w, win_h, GADGET_TITLE .. "  " .. VersionText())
  dialog:AddLabelField("Summary", SummaryHtml(g_scan))
  dialog:AddLabelField("ToolTable", TableHtml(g_scan))
  dialog:AddLabelField("Status", StatusHtml(g_scan))
  dialog:AddLabelField("Version", VersionText())
  dialog:AddTextField("Screen", "")
  dialog:AddTextField("WinSize", "")
  dialog:AddTextField("ZoomAdj", string.format("%.2f", s.zoom_adj or 1))
  dialog:AddTextField("CanAssign", g_scan.tools_needing_change > 0 and "1" or "0")
  dialog:AddTextField("Action", "")
  dialog:ShowDialog()

  RememberWindow(dialog, s, win_w, win_h)

  local action = ""
  pcall(function() action = dialog:GetTextField("Action") or "" end)
  if action == "assign" and g_scan.tools_needing_change > 0 then
    AssignAndConfirm(gadget_dir, s)
  end

  return true
end
