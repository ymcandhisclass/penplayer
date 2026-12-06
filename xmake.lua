add_rules("mode.release", "mode.debug")
set_languages("c++17")
add_cxflags("-fPIC")

local version = "0.1.0"
if os.isfile(path.join(os.scriptdir(), "VERSION")) then
    local content = io.readfile(path.join(os.scriptdir(), "VERSION"))
    if content then
        content = content:gsub("%s+$", "")
        if #content > 0 then
            version = content
        end
    end
end

-- PenPlayer 宿主程序：Qt Quick 应用，解码交给 FFmpegPlayer QML 插件。
target("penplayer")
    set_kind("binary")
    add_rules("qt.quickapp")
    add_files("src/*.cpp")
    add_headerfiles("src/*.hpp")
    add_includedirs("src")
    add_defines('PENPLAYER_VERSION="' .. version .. '"')
    add_frameworks("QtQuick", "QtQml", "QtGui", "QtCore")
    if is_plat("linux") then
        add_syslinks("pthread", "dl")
    end
