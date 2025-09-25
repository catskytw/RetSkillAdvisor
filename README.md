# RetSkillAdvisor

**RetSkillAdvisor** 是一個 World of Warcraft 插件（AddOn），專為 **懲戒聖騎士 (Retribution Paladin)** 設計，能即時顯示「下一招建議」的技能提示。它會依據快捷欄技能的冷卻狀態與聖能 (Holy Power) 數量，動態決策最優先的輸出技能，幫助玩家在戰鬥中保持最佳化循環。

## 功能特色
- **快捷欄檢測**：僅依據快捷欄按鍵亮起/冷卻狀態，避免因免費觸發或特殊天賦造成誤判。
- **聖能管理**：確保聖能不會溢出 (>5)，在 ≥3 聖能時建議使用終結技。
- **審判增傷判斷**：盡可能在終結技前先打出 **審判 (Judgment)**，享受 20% 增傷。
- **灰燼甦醒/聖光之槌處理**：自動辨識灰燼甦醒後的「聖光之槌」替換。
- **圖示提示**：獨立顯示下一個與下一下一個建議技能，並在下方顯示對應的快捷鍵綁定。
- **自訂功能**：
  - `/rsa aoe`：切換單體/範圍模式（終結技改用神性風暴）。
  - `/rsa pause`：暫停/恢復插件，並隱藏或顯示提示 UI。
  - `/rsa test`：進入測試模式，隨機顯示技能建議，方便調整位置與測試介面。
  - `/rsa lock`：鎖定或解鎖提示框位置。
  - `/rsa reset`：重設提示框位置到螢幕中央。
  - `/rsa preferbar on|off`：切換是否只依據快捷欄狀態 (ON) 或允許後備判斷 (OFF)。
  - `/rsa debug`：輸出診斷資訊（技能 ID、快捷欄 slot、冷卻狀態）。
<img width="481" height="163" alt="image" src="https://github.com/user-attachments/assets/83f3fa51-859d-40d5-85d1-f3124a0d7100" />

## 安裝方式
1. 將此專案 Clone 或下載到本機：
   ```bash
   git clone https://github.com/catskytw/RetSkillAdvisor.git
   ```

2. 複製整個資料夾到 WoW AddOns 資料夾：
   ```
   World of Warcraft/_retail_/Interface/AddOns/RetSkillAdvisor/
   ```

3. 確保目錄下至少有：
   - `RetSkillAdvisor.lua`
   - `RetSkillAdvisor.toc`

4. 重新啟動遊戲，在角色選單的插件管理啟用 **RetSkillAdvisor**。

## 使用說明
- 進入遊戲後，提示框會自動顯示在螢幕中央（可拖曳移動）。
- 系統會根據當前聖能與快捷欄技能狀態，動態顯示最佳下一招技能。
- 主要技能優先順序包含：
  - 灰燼甦醒 / 聖光之槌
  - 審判（buff 增傷）
  - 最終裁決 / 神性風暴（依單體或 AoE 模式）
  - 輔助產能技：正義之刃、憤怒之錘、神聖鳴響、審判

## 相容性
- 測試版本：**WoW 11.2**
- 僅支援 **懲戒聖騎士 (Retribution Paladin)** 專精。

## 開發狀態
- 目前版本：**v1.7.4**
- 功能：已能穩定顯示技能建議與避免聖能溢出。
- 待辦：未來可能加入更精細的 DPS 模擬與光環追蹤優化。

## 授權 License
自由修改與再散布。大家開心玩遊戲。

---

### 範例截圖
<img width="1662" height="928" alt="image" src="https://github.com/user-attachments/assets/571cd11f-e840-474a-a027-1aca07ad7055" />
