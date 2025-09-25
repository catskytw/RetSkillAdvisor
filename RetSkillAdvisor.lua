-- RetSkillAdvisor.lua
-- WoW 懲戒聖騎「下一招建議」AddOn — v1.7.2
-- 修正：移除 UnitDebuff 依賴，judgmentAura() 全改用 AuraUtil/C_UnitAuras，避免 nil 錯誤
-- 目標：最佳化排程
--  A) 盡量避免聖能溢出（>5）
--  B) 儘可能在終結技之前施放「審判」以吃到 20% 增傷（若不會導致溢出）
--  C) 僅以「快捷欄亮起 + 不在冷卻」為推薦條件（讀 action bar 狀態）

local ADDON_NAME, ns = ...
local f = CreateFrame("Frame")

-- =====================
-- 可調參數
-- =====================
local CONFIG = {
  aoe = false,          -- AoE：終結技用神性風暴；單體用最終裁決
  showNext2 = true,     -- 顯示下一招與下一下一招
  iconSize = 64,
  icon2Size = 40,
  offsetY = -140,
  gcdMax   = 1.5,       -- 視為 GCD 的最長持續；僅做冷卻判斷基準
  gcdSlack = 0.09,      -- 容錯時間
  testMode = false,
  preferBarOnly = true, -- true：僅用快捷欄狀態；false：允許後備 IsUsableSpell 建議（不驗 CD）
}

-- =====================
-- SpellIDs（含置換/多 ID 別名）
-- =====================
local RAW_SPELLS = {
  BLADE_OF_JUSTICE = 184575,
  JUDGMENT         = 20271,
  WAKE_OF_ASHES    = 255937,
  HAMMER_OF_WRATH  = 24275,
  FINAL_VERDICT    = {383328, 383329, 85256}, -- 你實測：383328；另含 383329 / 85256
  DIVINE_STORM     = 53385,
  FINAL_RECKONING  = 343721,
  DIVINE_TOLL      = {304971, 312952, 375576},
}

local function hasPlayerSpell(spellID)
  if C_Spell and C_Spell.IsSpellKnown then return C_Spell.IsSpellKnown(spellID) end
  if type(IsPlayerSpell) == "function" then return IsPlayerSpell(spellID) end
  return false
end

local SPELLS = {}
local ALIASES_BY_RESOLVED = {}
local function resolveSpellIdAndAliases(k, idOrList)
  local resolved
  local aliases = {}
  if type(idOrList) == "table" then
    for _, id in ipairs(idOrList) do aliases[#aliases+1] = id end
    for _, id in ipairs(idOrList) do if hasPlayerSpell(id) then resolved = id; break end end
    resolved = resolved or idOrList[1]
  else
    resolved = idOrList; aliases = {idOrList}
  end
  SPELLS[k] = resolved
  ALIASES_BY_RESOLVED[resolved] = aliases
end
for k, v in pairs(RAW_SPELLS) do resolveSpellIdAndAliases(k, v) end

-- =====================
-- 快捷欄 slot 對應（支援別名/置換）
-- =====================
local resolvedToSlot = {}
local function findActionSlotByAny(resolvedID)
  if resolvedToSlot[resolvedID] then return resolvedToSlot[resolvedID] end
  -- 優先使用官方反查 API（若可用）
  if C_ActionBar and C_ActionBar.FindSpellActionButtons then
    local aliases = ALIASES_BY_RESOLVED[resolvedID] or {resolvedID}
    for _, aid in ipairs(aliases) do
      local slots = C_ActionBar.FindSpellActionButtons(aid)
      if slots and #slots > 0 then resolvedToSlot[resolvedID] = slots[1]; return slots[1] end
    end
  end
  -- 後備：掃描 1~180
  local aliases = ALIASES_BY_RESOLVED[resolvedID] or {resolvedID}
  for slot=1,180 do
    local t, id = GetActionInfo(slot)
    if t == "spell" and id then
      for _, aid in ipairs(aliases) do if id == aid then resolvedToSlot[resolvedID] = slot; return slot end end
    end
  end
  return nil
end

local function clearActionCache()
  if type(wipe)=="function" then wipe(resolvedToSlot) else resolvedToSlot = {} end
end

-- =====================
-- 可用 / 冷卻判斷（快捷欄亮起為主）
-- =====================
local function actionReadyBySlot(slot)
  if not slot then return false end
  local usable = true
  if type(IsUsableAction)=="function" then usable = select(1, IsUsableAction(slot)) and true or false end
  if not usable then return false end
  local start, dur, enabled = GetActionCooldown(slot)
  if enabled == 0 then return false end
  local left = (start and dur) and (start + dur - GetTime()) or 0
  return (left <= (CONFIG.gcdMax + CONFIG.gcdSlack))
end

local function actionReady(resolvedID)
  if CONFIG.testMode then return true end
  local slot = findActionSlotByAny(resolvedID)
  return actionReadyBySlot(slot)
end

-- 後備：當 preferBarOnly=false 且找不到按鈕時，允許用 IsUsableSpell 檢查（不讀冷卻，僅作建議）
local function fallbackUsableBySpellIDs(idList)
  for _, id in ipairs(idList) do
    if hasPlayerSpell(id) then
      if C_Spell and C_Spell.IsSpellUsable then
        local u = C_Spell.IsSpellUsable(id); if type(u)=="table" then u=u[1] end; if u then return id end
      elseif type(IsUsableSpell)=="function" then
        local u = IsUsableSpell(id); if type(u)=="table" then u=u[1] end; if u then return id end
      end
    end
  end
  return nil
end

local function isKnown(resolvedID)
  return resolvedID and hasPlayerSpell(resolvedID)
end

local function usable(resolvedID)
  return isKnown(resolvedID) and actionReady(resolvedID)
end

-- =====================
-- 資源 / 目標
-- =====================
local function holyPower()
  if CONFIG.testMode then return math.random(0,5) end
  local p = (Enum and Enum.PowerType and Enum.PowerType.HolyPower) or 9
  return UnitPower("player", p)
end

local function targetOk()
  if CONFIG.testMode then return true end
  return UnitExists("target") and UnitCanAttack("player","target") and not UnitIsDead("target")
end

-- 安全取得法術名稱
local function getSpellNameSafe(id)
  if C_Spell and C_Spell.GetSpellInfo then
    local info = C_Spell.GetSpellInfo(id)
    return info and info.name or nil
  elseif type(GetSpellInfo) == "function" then
    return (GetSpellInfo(id))
  end
  return nil
end

-- 審判 Debuff 偵測（AuraUtil / C_UnitAuras）
local function judgmentAura()
  local jName = getSpellNameSafe(SPELLS.JUDGMENT)
  if not jName or not UnitExists("target") then return false, 0 end

  -- 新式：用 AuraUtil.ForEachAura（Retail 11.x 可用）
  if AuraUtil and AuraUtil.ForEachAura then
    local foundLeft
    AuraUtil.ForEachAura("target", "HARMFUL", nil, function(a)
      if a and a.name == jName and a.sourceUnit == "player" then
        local left = (a.expirationTime or 0) - GetTime()
        foundLeft = (left and left > 0) and left or 0
        return true -- stop iteration
      end
    end)
    if foundLeft ~= nil then return foundLeft > 0, foundLeft end
  end

  -- 舊式：FindAuraByName 後備（若可用）
  if AuraUtil and AuraUtil.FindAuraByName then
    local name, _, _, _, duration, expirationTime, source = AuraUtil.FindAuraByName(jName, "target", "HARMFUL|PLAYER")
    if expirationTime then return true, expirationTime - GetTime() end
  end

  return false, 0
end

-- =====================
-- 快捷鍵文字顯示（支援別名/置換）
-- =====================
local function bindingForSlot(slot)
  local bar = math.floor((slot-1)/12) + 1
  local btn = ((slot-1) % 12) + 1
  local prefixes = {
    [1] = "ACTIONBUTTON",
    [2] = "MULTIACTIONBAR1BUTTON",
    [3] = "MULTIACTIONBAR2BUTTON",
    [4] = "MULTIACTIONBAR3BUTTON",
    [5] = "MULTIACTIONBAR4BUTTON",
    [6] = "MULTIACTIONBAR5BUTTON",
    [7] = "MULTIACTIONBAR6BUTTON",
    [8] = "MULTIACTIONBAR7BUTTON",
    [9] = "MULTIACTIONBAR8BUTTON",
  }
  local prefix = prefixes[bar] or "ACTIONBUTTON"
  local key = GetBindingKey(prefix..btn)
  if not key and bar ~= 1 then key = GetBindingKey("ACTIONBUTTON"..btn) end
  return key or ""
end

local spellToKey = {}
local function keyForSpell(resolvedID)
  if not resolvedID then return "" end
  if spellToKey[resolvedID] then return spellToKey[resolvedID] end
  local slot = findActionSlotByAny(resolvedID)
  if slot then
    local key = bindingForSlot(slot)
    spellToKey[resolvedID] = key or ""
    return spellToKey[resolvedID]
  end
  return ""
end

local function clearKeyCache()
  if type(wipe)=="function" then wipe(spellToKey) else spellToKey = {} end
end

-- =====================
-- 灰燼後的動態替換（聖光之槌）
-- =====================
local function wakeFollowupSpell()
  local slot = findActionSlotByAny(SPELLS.WAKE_OF_ASHES)
  if not slot then return nil end
  local t, id = GetActionInfo(slot)
  if t == "spell" and id and id ~= SPELLS.WAKE_OF_ASHES and actionReadyBySlot(slot) then
    return id
  end
  return nil
end

-- =====================
-- 決策邏輯（最佳化：避免溢出 + 終結前上審判）
-- =====================
local GEN_GAIN = {
  [SPELLS.JUDGMENT]         = 2,
  [SPELLS.DIVINE_TOLL]      = 2,
  [SPELLS.BLADE_OF_JUSTICE] = 2,
  [SPELLS.HAMMER_OF_WRATH]  = 1,
  [SPELLS.WAKE_OF_ASHES]    = 3, -- 正確：灰燼 +3
}

local function wouldOverflow(hp, gain) return (hp + (gain or 0)) > 5 end

local function chooseSpender()
  if CONFIG.aoe and actionReady(SPELLS.DIVINE_STORM) then return SPELLS.DIVINE_STORM end
  if actionReady(SPELLS.FINAL_VERDICT) then return SPELLS.FINAL_VERDICT end
  if not CONFIG.preferBarOnly then
    local id = fallbackUsableBySpellIDs(ALIASES_BY_RESOLVED[SPELLS.FINAL_VERDICT] or {SPELLS.FINAL_VERDICT})
    if id then return SPELLS.FINAL_VERDICT end
  end
  if actionReady(SPELLS.DIVINE_STORM) then return SPELLS.DIVINE_STORM end
  return nil
end

local function push(out, id)
  if not id then return end
  for i=1,#out do if out[i]==id then return end end
  table.insert(out, id)
end

local function priority()
  if not targetOk() then return {} end
  local out = {}
  local hp  = holyPower()
  local jUp, jLeft = judgmentAura()

  -- (0) 灰燼後續（聖光之槌）：立即打
  local wf = wakeFollowupSpell(); if wf then push(out, wf) end

  -- (1) 安全使用灰燼（只在 hp <= 2 時，不致溢出）
  if actionReady(SPELLS.WAKE_OF_ASHES) and hp <= 2 then
    -- 若 hp 低且未上審判，且「審判→灰燼」不溢出，先審判
    if not jUp and actionReady(SPELLS.JUDGMENT)
      and not wouldOverflow(hp, GEN_GAIN[SPELLS.JUDGMENT])
      and not wouldOverflow(hp + GEN_GAIN[SPELLS.JUDGMENT], GEN_GAIN[SPELLS.WAKE_OF_ASHES]) then
      push(out, SPELLS.JUDGMENT); hp = math.min(5, hp + GEN_GAIN[SPELLS.JUDGMENT]); jUp = true
    end
    -- 再放灰燼（hp<=2 已保證不溢出）
    push(out, SPELLS.WAKE_OF_ASHES)
  end

  -- (2) 若已有終結可打，盡量先上審判（不溢出）再終結；hp≥4 可先最終清算
  local spender = chooseSpender()
  if hp >= 3 and spender then
    if not jUp and actionReady(SPELLS.JUDGMENT) and not wouldOverflow(hp, GEN_GAIN[SPELLS.JUDGMENT]) then
      push(out, SPELLS.JUDGMENT); hp = math.min(5, hp + GEN_GAIN[SPELLS.JUDGMENT]); jUp = true
    end
    if hp >= 4 and actionReady(SPELLS.FINAL_RECKONING) then push(out, SPELLS.FINAL_RECKONING) end
    push(out, spender)
  end

  -- (3) 不足 3：產能（需避免溢出，優先審判 buff）
  if hp < 3 then
    if actionReady(SPELLS.JUDGMENT) and not wouldOverflow(hp, GEN_GAIN[SPELLS.JUDGMENT]) then push(out, SPELLS.JUDGMENT); hp = math.min(5, hp + 2); jUp = true end
    if actionReady(SPELLS.DIVINE_TOLL) and not wouldOverflow(hp, GEN_GAIN[SPELLS.DIVINE_TOLL]) then push(out, SPELLS.DIVINE_TOLL); hp = math.min(5, hp + 2) end
    if actionReady(SPELLS.BLADE_OF_JUSTICE) and not wouldOverflow(hp, GEN_GAIN[SPELLS.BLADE_OF_JUSTICE]) then push(out, SPELLS.BLADE_OF_JUSTICE); hp = math.min(5, hp + 2) end
    if actionReady(SPELLS.HAMMER_OF_WRATH) and not wouldOverflow(hp, GEN_GAIN[SPELLS.HAMMER_OF_WRATH]) then push(out, SPELLS.HAMMER_OF_WRATH); hp = math.min(5, hp + 1) end
  end

  return out
end

local function pickNext()
  local cand = priority()
  for i=1, #cand do if actionReady(cand[i]) then return cand[i], cand[i+1] end end
  return nil, nil
end

-- =====================
-- UI
-- =====================
local holder = CreateFrame("Frame", "RetSkillAdvisorHolder", UIParent)
holder:SetSize(CONFIG.iconSize, CONFIG.iconSize)
holder:SetPoint("CENTER", UIParent, "CENTER", 0, CONFIG.offsetY)
holder:SetClampedToScreen(true)
holder:EnableMouse(true)
holder:SetMovable(true)
holder:RegisterForDrag("LeftButton")
holder:SetScript("OnDragStart", function(self) if not holder.locked then self:StartMoving() end end)
holder:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
holder.bg = holder:CreateTexture(nil, "BACKGROUND")
holder.bg:SetAllPoints(); holder.bg:SetColorTexture(0,0,0,0.25)

local function makeIcon(size)
  local frame = CreateFrame("Frame", nil, holder)
  frame:SetSize(size,size)
  frame.tex = frame:CreateTexture(nil, "ARTWORK"); frame.tex:SetAllPoints()
  frame.key = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  frame.key:SetPoint("TOP", frame, "BOTTOM", 0, -2)
  frame.key:SetTextColor(1,1,1,1)
  return frame
end

local icon1 = makeIcon(CONFIG.iconSize); icon1:SetPoint("CENTER")
local icon2 = makeIcon(CONFIG.icon2Size); icon2:SetPoint("LEFT", icon1, "RIGHT", 12, 0)

local function getSpellTextureSafe(id)
  if not id then return nil end
  if C_Spell and C_Spell.GetSpellTexture then return C_Spell.GetSpellTexture(id) end
  if type(GetSpellTexture)=="function" then return GetSpellTexture(id) end
  return nil
end

local function updateIcons()
  local s1, s2 = pickNext()
  if s1 then icon1:Show(); icon1.tex:SetTexture(getSpellTextureSafe(s1)); icon1.key:SetText(keyForSpell(s1)) else icon1:Hide() end
  if CONFIG.showNext2 and s2 then icon2:Show(); icon2.tex:SetTexture(getSpellTextureSafe(s2)); icon2.key:SetText(keyForSpell(s2)) else icon2:Hide() end
end

-- =====================
-- 事件
-- =====================
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("UNIT_POWER_FREQUENT")
f:RegisterEvent("SPELL_UPDATE_COOLDOWN")
f:RegisterEvent("ACTIONBAR_UPDATE_COOLDOWN")
f:RegisterEvent("ACTIONBAR_UPDATE_STATE")
f:RegisterEvent("SPELLS_CHANGED")
f:RegisterEvent("PLAYER_TALENT_UPDATE")
f:RegisterEvent("UPDATE_BINDINGS")
f:RegisterEvent("ACTIONBAR_SLOT_CHANGED")

f:SetScript("OnEvent", function(self, event, ...)
  if event == "PLAYER_ENTERING_WORLD" then
    holder:Show(); clearActionCache(); clearKeyCache()
  elseif event == "UNIT_POWER_FREQUENT" then
    local unit = ...; if unit ~= "player" then return end
  elseif event == "UPDATE_BINDINGS" or event == "ACTIONBAR_SLOT_CHANGED" then
    clearActionCache(); clearKeyCache()
  end
  if not CONFIG.testMode then updateIcons() end
end)

C_Timer.After(0.5, function() clearActionCache(); clearKeyCache(); updateIcons() end)

-- =====================
-- Slash 指令 + Debug
-- =====================
local testTicker=nil
SLASH_RETSKILLADVISOR1 = "/rsa"
SlashCmdList["RETSKILLADVISOR"] = function(msg)
  msg=(msg or ""):lower()
  if msg:match("^%s*$") then
    print("|cff00ff00RetSkillAdvisor|r v1.7.2 — aoe=", CONFIG.aoe and "ON" or "OFF", ", showNext2=", CONFIG.showNext2 and "ON" or "OFF", ", testMode=", CONFIG.testMode and "ON" or "OFF", ", preferBarOnly=", CONFIG.preferBarOnly and "ON" or "OFF")
    print("/rsa aoe            — 切換 AoE 模式 (toggle)")
    print("/rsa lock           — 鎖定/解鎖圖示位置")
    print("/rsa reset          — 重設提示框位置")
    print("/rsa test           — 開/關 測試模式")
    print("/rsa preferbar on|off — 僅用快捷欄狀態（ON）或允許後備（OFF）")
    print("/rsa debug          — 印出關鍵技能的快捷欄與可用狀態")
    return
  end
  if msg:find("aoe") then CONFIG.aoe = not CONFIG.aoe; print("AoE 模式：", CONFIG.aoe and "ON" or "OFF"); updateIcons(); return end
  if msg:find("preferbar") then local v = msg:match("preferbar%s+(on|off)"); CONFIG.preferBarOnly = (v=="on"); print("preferBarOnly:", CONFIG.preferBarOnly and "ON" or "OFF"); return end
  if msg:find("lock") then holder.locked=not holder.locked; print("圖示位置鎖定：", holder.locked and "ON" or "OFF"); holder.bg:SetShown(not holder.locked); return end
  if msg:find("reset") then holder:ClearAllPoints(); holder:SetPoint("CENTER", UIParent, "CENTER", 0, CONFIG.offsetY); holder:Show(); clearActionCache(); clearKeyCache(); updateIcons(); print("位置已重設。"); return end
  if msg:find("test") then CONFIG.testMode=not CONFIG.testMode; print("測試模式：", CONFIG.testMode and "ON" or "OFF"); if CONFIG.testMode then if testTicker and testTicker.Cancel then testTicker:Cancel() end; testTicker=C_Timer.NewTicker(1.0, function() updateIcons() end); holder:Show() else if testTicker and testTicker.Cancel then testTicker:Cancel() end; testTicker=nil; updateIcons() end; return end
  if msg:find("debug") then
    print("----- RSA Debug -----")
    print("HolyPower:", holyPower())
    local check = {"FINAL_VERDICT","DIVINE_STORM","JUDGMENT","BLADE_OF_JUSTICE","HAMMER_OF_WRATH","WAKE_OF_ASHES","FINAL_RECKONING","DIVINE_TOLL"}
    for _, key in ipairs(check) do
      local id = SPELLS[key]
      local slot = findActionSlotByAny(id)
      if slot then
        local usable = select(1, IsUsableAction(slot)) and true or false
        local s,d,e = GetActionCooldown(slot)
        local left = (s and d) and (s+d-GetTime()) or 0
        print(key, "id="..id, "slot="..slot, "usable="..tostring(usable), string.format("cd=%.1f", left))
      else
        print(key, "id="..id, "slot=nil (not on bar)")
      end
    end
    return
  end
  print("未知參數，輸入 /rsa 顯示說明")
end
