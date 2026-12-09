import Foundation

/// The small Lua app VisionClaude runs on Halo, and how it gets there.
/// Halo has no fixed photo or mic protocol: the host uploads a Lua app that
/// answers `HaloCommand`s with `HaloMessage`s (the brilliant_sdk pattern,
/// see camera.lua and audio.lua there).
enum HaloLuaApp {
    static let fileName = "visionclaude.lua"
    static let module = "visionclaude"
    /// What the app prints once its loop is running.
    static let readyLine = "vc ready"
    /// What each upload statement prints when it worked.
    static let okLine = "1"

    static let source = """
    local q, qh, qt = {}, 0, 0
    frame.bluetooth.receive_callback(function(d) qt = qt + 1; q[qt] = d end)
    local QUALITY = {'VERY_LOW', 'LOW', 'MEDIUM', 'HIGH', 'VERY_HIGH'}
    local function send(p)
      local t = frame.time.utc() + 2
      while not pcall(frame.bluetooth.send, p) do
        if frame.time.utc() > t then error('vc send timeout') end
        frame.sleep(0.002)
      end
    end
    local function size()
      local s = math.min(frame.bluetooth.max_length() - 1, 240)
      return s - s % 2
    end
    local cam, mic = nil, false
    print('\(readyLine)')
    while true do
      local ok, err = pcall(function()
        while qh < qt do
          qh = qh + 1
          local d = q[qh]
          q[qh] = nil
          local c = string.byte(d, 1)
          if c == 0x0D then
            frame.camera.power_save(false)
            frame.camera.capture{quality = QUALITY[(string.byte(d, 2) or 3) + 1]}
            cam = 'wait'
          elseif c == 0x30 then
            frame.microphone.start{sample_rate = string.byte(d, 2) * 1000, bit_depth = 16, aec = true}
            mic = true
          elseif c == 0x31 then
            pcall(frame.microphone.stop)
          elseif c == 0x40 then
            frame.speaker.start{encoder = 'pcm', sample_rate = string.byte(d, 2) * 1000, channels = 1, volume = string.byte(d, 3)}
          elseif c == 0x41 then
            pcall(frame.speaker.stop)
          end
        end
        if cam == 'wait' and frame.camera.image_ready() then cam = 'send' end
        if cam == 'send' then
          for _ = 1, 4 do
            local j = frame.camera.read(size())
            if j == nil then
              send(string.char(0x08))
              cam = nil
              frame.camera.power_save(true)
              break
            elseif j ~= '' then
              send(string.char(0x07) .. j)
            end
          end
        end
        if mic then
          for _ = 1, 4 do
            local a = frame.microphone.read(size())
            if a == nil then
              send(string.char(0x06))
              mic = false
              break
            elseif a == '' then
              break
            end
            send(string.char(0x05) .. a)
          end
        end
        frame.sleep(0.002)
      end)
      if not ok then
        print(err)
        pcall(frame.microphone.stop)
        pcall(frame.speaker.stop)
        break
      end
    end
    """

    /// The Lua statements, each at most `maxLength` UTF-8 bytes, that save
    /// the app to Halo's filesystem. Each prints `okLine` when it worked;
    /// send them one at a time, then `runStatement`.
    static func uploadStatements(maxLength: Int, source: String = source) -> [String] {
        let open = "f=frame.file.open('\(fileName)','w');print(\(okLine))"
        let close = "f:close();print(\(okLine))"
        let overhead = "f:write(\"\");print(\(okLine))".utf8.count
        let room = max(8, maxLength - overhead)
        return [open] + chunks(escape(source), maxBytes: room).map { "f:write(\"\($0)\");print(\(okLine))" } + [close]
    }

    /// Starts the app; it prints `readyLine` and never returns.
    static let runStatement = "package.loaded['\(module)']=nil;require('\(module)')"

    /// `text` as the inside of a double-quoted Lua string.
    static func escape(_ text: String) -> String {
        var out = ""
        for ch in text.replacingOccurrences(of: "\r", with: "") {
            switch ch {
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\t": out += "\\t"
            case "\"": out += "\\\""
            case "'": out += "\\'"
            default: out.append(ch)
            }
        }
        return out
    }

    /// Splits an escaped string into pieces of at most `maxBytes` UTF-8
    /// bytes, never inside an escape sequence or a character.
    static func chunks(_ escaped: String, maxBytes: Int) -> [String] {
        var pieces: [String] = []
        var current = ""
        var currentBytes = 0
        var pendingEscape = ""
        for ch in escaped {
            // Keep a backslash with the character it escapes.
            if pendingEscape.isEmpty && ch == "\\" {
                pendingEscape = "\\"
                continue
            }
            let unit = pendingEscape + String(ch)
            pendingEscape = ""
            let bytes = unit.utf8.count
            if currentBytes + bytes > maxBytes && !current.isEmpty {
                pieces.append(current)
                current = ""
                currentBytes = 0
            }
            current += unit
            currentBytes += bytes
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}
