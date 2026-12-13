local _, FF = ...

-- /ff main menu. Left: every module with an on/off switch.
-- Right: the selected module's settings, described by the module itself:
--   FF.Settings("Key", function(L) L:Header("..."); L:Toggle(...) ... end)
-- A page can have tabs: FF.Settings("Key", function(L, tab) ... end, { "One", "Two" })
-- calls the function once per tab, with tab = 1, 2...
local C = FF.C
local builders, pages = {}, {}
local pageTabs, openTab = {}, {} -- [key] = tab names / the tab last shown
local win, selected

function FF.Settings(key, builder, tabs)
    builders[key] = builder
    pageTabs[key] = tabs
end

local NAV_W, WIN_W, WIN_H = 242, 1080, 830

-- The sidebar's groups, each under a thin line; modules without one come first
local GROUPS = { "raid", "other" }

local function entries()
    local list = {}
    for _, e in ipairs(FF.catalog) do
        list[#list + 1] = e
    end
    return list
end

local function needsReload()
    for _, e in ipairs(FF.catalog) do
        local m = FF.modules[e.key]
        if FF.IsEnabled(e.key) ~= (m and m.loaded or false) then
            return true
        end
    end
    return false
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------
local function buildPage(e)
    local holder = CreateFrame("Frame", nil, win.right)
    holder:SetAllPoints()

    local title = FF.Text(holder, "title")
    title:SetPoint("TOPLEFT", 16, -14)
    title:SetText(e.title)
    local desc = FF.Text(holder, "small")
    desc:SetPoint("TOPLEFT", 16, -37)
    desc:SetJustifyH("LEFT")
    desc:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    desc:SetText(e.desc or "")
    local m = FF.modules[e.key]
    local preview = m and m.loaded and m.Preview
    desc:SetWidth(WIN_W - NAV_W - 34 - (preview and 104 or 0))

    local top = 37 + math.ceil(desc:GetStringHeight()) + 12
    local width = WIN_W - NAV_W - 24

    -- Modules with something on screen show it filled with sample data
    if preview then
        local btn = FF.UI.Button(holder, "Preview", 80, 22, function()
            m.Preview()
        end, "Shows how this looks with your current settings, using sample data. Press again to hide.")
        btn:SetPoint("TOPRIGHT", -14, -10)
    end

    local names = m and m.loaded and builders[e.key] and pageTabs[e.key]
    local TAB_H = 32

    holder.tabs = {}
    for i = 1, names and #names or 1 do
        local scroll = FF.UI.Scroll(holder)
        scroll:SetPoint("TOPLEFT", 0, -(top + (names and TAB_H + 6 or 0)))
        scroll:SetPoint("BOTTOMRIGHT", -4, 4)
        scroll.child:SetWidth(width)
        local L = FF.UI.Layout(scroll.child, width)
        if not (m and m.loaded) then
            L:Header("Module is off")
            L:Desc(FF.IsEnabled(e.key)
                and "This module was just turned on. Reload the UI to load it and see its settings."
                or "Turn the switch on the left on, then reload the UI to use this module. While off it uses no memory.")
        elseif builders[e.key] then
            builders[e.key](L, i)
        end
        L:CloseCard()
        scroll.child:SetHeight(L.y + 12)
        local tab = { layout = L, scroll = scroll }
        holder.tabs[i] = tab

        if names then
            local b = CreateFrame("Button", nil, holder)
            local text = FF.Text(b)
            text:SetPoint("CENTER")
            text:SetText(names[i])
            b:SetSize(math.max(150, math.ceil(text:GetStringWidth()) + 32), TAB_H)
            FF.Skin(b, "row")
            if i == 1 then
                b:SetPoint("TOPLEFT", 16, -(top - 6))
            else
                b:SetPoint("LEFT", holder.tabs[i - 1].button, "RIGHT", 6, 0)
            end
            function b:Paint(hover)
                local on = holder.tab == i
                -- the open tab is filled blue, like a switch that is on
                FF.SetBg(self, on and { C.accent[1] * 0.6, C.accent[2] * 0.6, C.accent[3] * 0.6, 1 }
                    or hover and C.hover or C.row)
                FF.SetBorder(self, (on or hover) and C.accent or C.border)
                text:SetTextColor(C.text[1], C.text[2], C.text[3])
            end
            b:SetScript("OnEnter", function(self) self:Paint(true) end)
            b:SetScript("OnLeave", function(self) self:Paint() end)
            b:SetScript("OnClick", function()
                holder:ShowTab(i)
            end)
            tab.button = b
        end
    end

    function holder:ShowTab(i)
        i = self.tabs[i] and i or 1
        self.tab = i
        openTab[e.key] = i
        for k, tab in ipairs(self.tabs) do
            tab.scroll:SetShown(k == i)
            if tab.button then
                tab.button:Paint()
            end
        end
        self.layout, self.scroll = self.tabs[i].layout, self.tabs[i].scroll
        self.layout:Refresh()
        self.scroll.Update()
    end
    holder:ShowTab(openTab[e.key] or 1)
    holder:Hide()
    return holder
end

local function showPage(key)
    selected = key
    for _, e in ipairs(FF.catalog) do
        if e.key == key and win.title then
            win.title:SetText(("Fresh Fixes  %s/|r  %s%s|r"):format(FF.Hex(C.muted), FF.Hex(C.accent), e.title))
        end
    end
    if win.results then
        win.results:Hide()
    end
    for k, p in pairs(pages) do
        p:SetShown(k == key)
    end
    local page = pages[key]
    if not page then
        for _, e in ipairs(entries()) do
            if e.key == key then
                page = buildPage(e)
                pages[key] = page
            end
        end
    end
    if page then
        page:Show()
        page.layout:Refresh()
        page.scroll.Update()
    end
    for _, row in ipairs(win.navRows) do
        row:Paint()
    end
end

---------------------------------------------------------------------------
-- Search: every page's headers, labels and buttons. Pages are built the
-- first time you search (only then), so this costs nothing until used.
---------------------------------------------------------------------------
local function pageFor(e)
    if not pages[e.key] then
        pages[e.key] = buildPage(e)
    end
    return pages[e.key]
end

local function flash(page, y)
    local scroll = page.scroll
    local child = scroll.child
    if not scroll.flash then
        scroll.flash = child:CreateTexture(nil, "BACKGROUND", nil, 1)
        scroll.flash:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
        scroll.flashTimer = CreateFrame("Frame", nil, scroll)
    end
    local t = scroll.flash
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", child, "TOPLEFT", 4, -y)
    t:SetSize(child:GetWidth() - 8, 30)
    t:Show()
    local left = 1.6
    scroll.flashTimer:SetScript("OnUpdate", function(self, dt)
        left = left - dt
        t:SetAlpha(math.max(0, left / 1.6) * 0.3)
        if left <= 0 then
            t:Hide()
            self:SetScript("OnUpdate", nil)
        end
    end)
end

local function goTo(key, y, tab)
    showPage(key)
    local page = pages[key]
    if page and tab then
        page:ShowTab(tab)
    end
    if page and y then
        local sc = page.scroll
        local max = math.max(0, sc.child:GetHeight() - sc:GetHeight())
        sc:SetVerticalScroll(math.max(0, math.min(max, y - 40)))
        sc.Update()
        flash(page, y)
    end
end

local function plain(text)
    return (text:gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$"))
end

local function search(query)
    local res = win.results
    query = plain(query or ""):lower()
    if #query < 2 then
        res:Hide()
        showPage(selected or FF.catalog[1].key)
        return
    end
    for _, p in pairs(pages) do
        p:Hide()
    end
    local found = {}
    for _, e in ipairs(entries()) do
        if (e.title .. " " .. (e.desc or "")):lower():find(query, 1, true) then
            found[#found + 1] = { key = e.key, title = e.title, text = e.desc or "", y = nil }
        end
        local page = pageFor(e)
        page:Hide()
        for k, tab in ipairs(page.tabs) do
            for _, l in ipairs(tab.layout.labels) do
                local t = plain(l.text)
                if t:lower():find(query, 1, true) then
                    found[#found + 1] = { key = e.key, title = e.title .. (l.header and not l.isHeader and ("  >  " .. l.header) or ""),
                        text = t, y = l.y, tab = k }
                end
            end
        end
    end
    res.rows = res.rows or {}
    local child = res.scroll.child
    for i, f in ipairs(found) do
        local r = res.rows[i]
        if not r then
            r = CreateFrame("Button", nil, child)
            r:SetHeight(42)
            FF.Skin(r, "row")
            r.text = FF.Text(r)
            r.text:SetPoint("TOPLEFT", 10, -5)
            r.text:SetPoint("RIGHT", -10, 0)
            r.text:SetJustifyH("LEFT")
            r.text:SetWordWrap(false)
            r.sub = FF.Text(r, "small")
            r.sub:SetPoint("BOTTOMLEFT", 10, 5)
            r.sub:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
            r:SetScript("OnEnter", function(self)
                FF.SetBg(self, C.hover)
            end)
            r:SetScript("OnLeave", function(self)
                FF.SetBg(self, C.row)
            end)
            r:SetScript("OnClick", function(self)
                goTo(self.key, self.y, self.tab)
            end)
            res.rows[i] = r
        end
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 10, -(i - 1) * 46)
        r:SetPoint("RIGHT", -12, 0)
        r.key, r.y, r.tab = f.key, f.y, f.tab
        r.text:SetText(f.text ~= "" and f.text or f.title)
        r.sub:SetText(f.title)
        r:Show()
    end
    for i = #found + 1, #res.rows do
        res.rows[i]:Hide()
    end
    res.count:SetText(#found == 0 and "Nothing matches." or (#found == 1 and "1 result" or (#found .. " results")))
    child:SetHeight(#found * 46 + 8)
    res:Show()
    res.scroll:SetVerticalScroll(0)
    res.scroll.Update()
end

local function buildSearch(nav)
    local box = FF.UI.Input(nav, NAV_W - 17, 22)
    box:SetWidth(NAV_W - 17)
    box:SetPoint("TOPLEFT", 8, -8)
    local e = box.edit
    local hint = FF.Text(box, "small")
    hint:SetPoint("LEFT", 6, 0)
    hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    hint:SetText("Search settings...")
    e:SetScript("OnTextChanged", function(self)
        local t = self:GetText()
        hint:SetShown(t == "")
        search(t)
    end)
    e:SetScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    e:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        local first = win.results.rows and win.results.rows[1]
        if win.results:IsShown() and first and first:IsShown() then
            goTo(first.key, first.y, first.tab)
        end
    end)
    win.search = e

    local res = CreateFrame("Frame", nil, win.right)
    res:SetAllPoints()
    local title = FF.Text(res, "title")
    title:SetPoint("TOPLEFT", 16, -14)
    title:SetText("Search")
    res.count = FF.Text(res, "small")
    res.count:SetPoint("TOPLEFT", 16, -37)
    res.count:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    res.scroll = FF.UI.Scroll(res)
    res.scroll:SetPoint("TOPLEFT", 0, -62)
    res.scroll:SetPoint("BOTTOMRIGHT", -4, 4)
    res.scroll.child:SetWidth(WIN_W - NAV_W - 24)
    res:Hide()
    win.results = res
end

-- A module was switched on/off: its page changes, and a reload is needed.
local function moduleToggled(key)
    for _, row in ipairs(win.navRows) do
        row:Dim()
    end
    if pages[key] then
        pages[key]:Hide()
        pages[key] = nil
    end
    win.reload:SetShown(needsReload())
    if selected == key then
        showPage(key)
    end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function build()
    win = FF.UI.Window("Options", "Fresh Fixes  " .. FF.Hex(C.muted) .. FF.version .. "|r", WIN_W, WIN_H, { strata = "HIGH", big = true })

    local nav = CreateFrame("Frame", nil, win)
    nav:SetPoint("TOPLEFT", 1, -(win.titleH + 1))
    nav:SetPoint("BOTTOMLEFT", 1, 42)
    nav:SetWidth(NAV_W)
    FF.Skin(nav, "panel", false)
    local navLine = nav:CreateTexture(nil, "BORDER")
    navLine:SetPoint("TOPRIGHT")
    navLine:SetPoint("BOTTOMRIGHT")
    navLine:SetWidth(1)
    navLine:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)

    local navScroll = FF.UI.Scroll(nav)
    navScroll:SetPoint("TOPLEFT", 0, -44)
    navScroll:SetPoint("BOTTOMRIGHT")
    win.navRows = {}
    local ROW_H, LINE_H = 32, 17
    for _, e in ipairs(entries()) do
        local row = CreateFrame("Button", nil, navScroll.child)
        row:SetHeight(ROW_H)
        FF.Skin(row, "panel", false)
        row.key, row.group = e.key, e.group
        row.sel = row:CreateTexture(nil, "ARTWORK")
        row.sel:SetPoint("TOPLEFT")
        row.sel:SetPoint("BOTTOMLEFT")
        row.sel:SetWidth(3)
        row.sel:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
        row.sel:Hide()
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT", 10, 0)
        row.icon:SetTexture(e.icon or 134400)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.text = FF.Text(row)
        if e.group then
            row.text:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
        else -- Profiles isn't a module: a button above the list
            FF.Skin(row, "row")
            row.icon:Hide()
            row.text:SetPoint("CENTER")
        end
        row.text:SetText(e.title)
        function row:Dim()
            local on = FF.IsEnabled(e.key)
            local c = on and C.text or C.muted
            self.text:SetTextColor(c[1], c[2], c[3])
            self.icon:SetDesaturated(not on)
            self.icon:SetAlpha(on and 1 or 0.5)
        end
        row:Dim()
        if not e.core then
            row.toggle = FF.UI.Toggle(row, function()
                return FF.IsEnabled(e.key)
            end, function(v)
                FF.core.modules[e.key] = v
                moduleToggled(e.key)
            end, "Turn " .. e.title .. " on or off (needs a UI reload)")
            row.toggle:SetPoint("RIGHT", -10, 0)
        end
        row:SetScript("OnClick", function()
            if win.search:GetText() ~= "" then
                win.search:SetText("") -- also returns to the selected page
            end
            showPage(e.key)
        end)
        -- the open page is blue: filled for the button, tinted for a module
        function row:Paint(hover)
            local on, a, p = selected == self.key, C.accent, C.panel
            if self.group then
                self.sel:SetShown(on)
                FF.SetBg(self, on and { p[1] + (a[1] - p[1]) * 0.3, p[2] + (a[2] - p[2]) * 0.3, p[3] + (a[3] - p[3]) * 0.3, 1 }
                    or hover and C.row or p)
            else
                FF.SetBg(self, on and { a[1] * 0.6, a[2] * 0.6, a[3] * 0.6, 1 } or hover and C.hover or C.row)
                FF.SetBorder(self, (on or hover) and a or C.border)
            end
        end
        row:SetScript("OnEnter", function(self) self:Paint(true) end)
        row:SetScript("OnLeave", function(self) self:Paint() end)
        win.navRows[#win.navRows + 1] = row
    end

    local y = 0
    local function place(group)
        for _, row in ipairs(win.navRows) do
            if row.group == group then
                row:SetPoint("TOPLEFT", group and 0 or 8, -y)
                row:SetPoint("TOPRIGHT", group and -1 or -9, -y)
                y = y + ROW_H
            end
        end
    end
    place(nil)
    for _, group in ipairs(GROUPS) do
        local line = navScroll.child:CreateTexture(nil, "ARTWORK")
        line:SetHeight(1)
        line:SetPoint("TOPLEFT", 10, -y - 8)
        line:SetPoint("TOPRIGHT", -11, -y - 8)
        line:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
        y = y + LINE_H
        place(group)
    end
    navScroll.child:SetHeight(y)
    for _, row in ipairs(win.navRows) do
        row:Paint()
    end

    win.right = CreateFrame("Frame", nil, win)
    win.right:SetPoint("TOPLEFT", nav, "TOPRIGHT", 0, 0)
    win.right:SetPoint("BOTTOMRIGHT", -1, 42)
    buildSearch(nav)

    local foot = CreateFrame("Frame", nil, win)
    foot:SetPoint("BOTTOMLEFT", 1, 1)
    foot:SetPoint("BOTTOMRIGHT", -1, 1)
    foot:SetHeight(40)
    FF.Skin(foot, "panel", false)
    local footLine = foot:CreateTexture(nil, "BORDER")
    footLine:SetPoint("TOPLEFT")
    footLine:SetPoint("TOPRIGHT")
    footLine:SetHeight(1)
    footLine:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
    FF.AddWindowOptions(win, foot)
    -- "Are you sure?" over the darkened window
    local confirm
    local function askReset()
        if not confirm then
            confirm = CreateFrame("Frame", nil, win)
            confirm:SetAllPoints()
            confirm:SetFrameLevel(win:GetFrameLevel() + 200)
            confirm:EnableMouse(true)
            confirm:EnableMouseWheel(true)
            confirm:SetScript("OnMouseWheel", function() end) -- the page behind stays put
            confirm:SetScript("OnHide", function(self) self:Hide() end) -- gone when the window reopens
            local dark = confirm:CreateTexture(nil, "BACKGROUND")
            dark:SetAllPoints()
            dark:SetColorTexture(0, 0, 0, 0.8)
            local card = FF.Skin(CreateFrame("Frame", nil, confirm), "card", C.cardBd)
            card:SetPoint("CENTER")
            local text = FF.Text(card, "title")
            text:SetPoint("TOP", 0, -24)
            text:SetText("Are you sure you want to full reset?")
            card:SetSize(math.max(340, math.ceil(text:GetStringWidth() or 0) + 64), 124)
            local yes = FF.UI.Button(card, "Yes", 100, 26, function()
                FF.core.pos = {}
                FF.Fire("FF_RESET_POSITIONS")
                ReloadUI()
            end)
            yes:SetPoint("BOTTOMRIGHT", card, "BOTTOM", -5, 22)
            local no = FF.UI.Button(card, "No", 100, 26, function() confirm:Hide() end)
            no:SetPoint("BOTTOMLEFT", card, "BOTTOM", 5, 22)
        end
        confirm:Show()
    end
    FF.AskFullReset = askReset -- its button is on the Profiles page
    win.reload = FF.UI.Button(foot, "Reload UI to apply", 150, 24, ReloadUI)
    win.reload:SetPoint("RIGHT", -8, 0)
    FF.SetBorder(win.reload, C.warn)
    -- The border pulses slowly: fades between dim and full, 1.2 s each way
    win.reload:HookScript("OnUpdate", function(self)
        local a = 0.6 + 0.4 * math.cos(GetTime() * math.pi / 1.2)
        for _, e in ipairs(self.ffEdges or {}) do
            e:SetAlpha(a) -- 0.2 to 1
        end
    end)
    win.reload:SetShown(needsReload())

    win:SetScript("OnShow", function()
        win.reload:SetShown(needsReload())
        if win.search:GetText() ~= "" then
            win.search:SetText("")
        end
        for _, row in ipairs(win.navRows) do
            if row.toggle then
                row.toggle:Refresh()
            end
        end
        if selected and pages[selected] then
            pages[selected].layout:Refresh()
        end
        FF.Fire("FF_OPTIONS", win, true)
    end)
    win:HookScript("OnHide", function()
        FF.Fire("FF_OPTIONS", win, false)
    end)
    showPage(FF.catalog[1].key)
end

-- Rebuild a module's page (for pages whose contents change, e.g. tracker lists).
function FF.RebuildSettings(key)
    if not win then
        return
    end
    local keep = pages[key] and pages[key].scroll:GetVerticalScroll() or 0
    if pages[key] then
        pages[key]:Hide()
        pages[key] = nil
    end
    if selected == key and win:IsShown() then
        showPage(key)
        -- stay where you were instead of jumping back to the top
        local sc = pages[key] and pages[key].scroll
        if sc then
            local max = math.max(0, sc.child:GetHeight() - sc:GetHeight())
            sc:SetVerticalScroll(math.min(keep, max))
            sc.Update()
        end
    end
end

-- key: the module's page, tab: which of its tabs
function FF.ShowOptions(key, tab)
    if not win then
        build()
    end
    if win:IsShown() and not key then
        win:Hide()
        return
    end
    win:Show()
    if key then
        showPage(key)
        if tab and pages[key] then
            pages[key]:ShowTab(tab)
        end
    end
end
