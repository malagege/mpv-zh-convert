local utils = require 'mp.utils'
local msg = require 'mp.msg'

-- ================= 配置區 =================
local options = {
    -- Simplified（簡體化）、Traditional（繁體化）、China（中國化）、Hongkong（香港化）、Taiwan（台灣化）、Pinyin（拼音化）、Bopomofo（注音化）、Mars（火星文）、WikiSimplified（維基簡體）、WikiTraditional（維基繁體）
    converter = "Taiwan", 
    -- 抓字幕檔案關鍵字去做轉換
    sc_keywords = { "sc", "chs", "simplified", "hans", "gb" },
    api_url = "https://api.zhconvert.org/convert",
}

-- ================= 工具函式 =================

local function is_sc_file(path)
    if not path then return false end
    local filename = path:lower()
    if filename:find("%.tc%.") then return false end
    
    for _, kw in ipairs(options.sc_keywords) do
        if filename:find(kw) then return true end
    end
    return false
end

local function fetch_conversion(text)
    msg.info("--- 準備發起 API 請求 ---")
    
    local request_data = { 
        text = text, 
        converter = options.converter 
    }
    
    local json_payload = utils.format_json(request_data)
    local tmp_path = os.tmpname()
    
    local tmp_file = io.open(tmp_path, "w")
    if not tmp_file then return nil end
    tmp_file:write(json_payload)
    tmp_file:close()

    local args = {
        "curl", "-s", "-X", "POST",
        "-H", "Content-Type: application/json",
        "-d", "@" .. tmp_path,
        options.api_url
    }
    
    local res = mp.command_native({
        name = "subprocess",
        capture_stdout = true,
        capture_stderr = true,
        args = args
    })

    os.remove(tmp_path)

    if res.status ~= 0 then
        msg.error("指令執行失敗: " .. (res.stderr or "unknown error"))
        return nil
    end

    local response = utils.parse_json(res.stdout)
    if not response then
        msg.error("無法解析 JSON")
        return nil
    end

    -- ================= 修正重點 =================
    -- 根據你的 Log，資料結構是 response.data.text
    if response.data and response.data.text then
        msg.info("轉換成功！取得文字長度: " .. #response.data.text)
        return response.data.text
    else
        msg.error("API 回傳結構與預期不符 (缺少 data.text)")
        msg.error("原始內容: " .. res.stdout)
        return nil
    end
    -- ===========================================
end

-- ================= 核心邏輯 =================

local function auto_run_conversion()
    msg.info("開始掃描外掛字幕...")
    local track_list = mp.get_property_native("track-list")
    
    -- 用來儲存找到的待轉換字幕資訊
    local tasks = {}

    for _, track in ipairs(track_list) do
        -- 注意：這裡必須使用 ["external-filename"] 和 ["external"]
        if track["type"] == "sub" and track["external"] then
            local path = track["external-filename"]
            if path and is_sc_file(path) then
                table.insert(tasks, path)
            end
        end
    end

    if #tasks == 0 then
        msg.info("未發現符合條件的簡體外掛字幕。")
        return
    end

    for _, target_sub in ipairs(tasks) do
        local dir, filename = utils.split_path(target_sub)
        local name_no_ext = filename:gsub("%.%w+$", "")
        local ext = filename:match("%.%w+$") or ".srt"
        local new_filename = name_no_ext .. ".tc" .. ext
        local new_path = utils.join_path(dir, new_filename)

        -- 檢查是否已存在
        local f = io.open(new_path, "r")
        if f then
            f:close()
            msg.info("繁體檔已存在: " .. new_filename)
            mp.commandv("sub-add", new_path, "select")
        else
            msg.info("正在轉換: " .. filename)
            local infile = io.open(target_sub, "r")
            if infile then
                local content = infile:read("*all")
                infile:close()

                local converted = fetch_conversion(content)
                if converted then
                    local outfile = io.open(new_path, "w")
                    outfile:write(converted)
                    outfile:close()
                    msg.info("轉換成功並儲存。")
                    mp.commandv("sub-add", new_path, "select")
                    mp.osd_message("已自動轉換繁體字幕")
                else
                    msg.error("API 轉換失敗")
                end
            end
        end
    end
end

-- ================= 事件綁定 =================

mp.register_event("file-loaded", function()
    -- 稍微延遲確保外部字幕已被 mpv 偵測並加入 track-list
    mp.add_timeout(0.5, auto_run_conversion)
end)
