add_rules("mode.release", "mode.debug")
set_languages("c++17")
add_cxflags("-fPIC")

-- 与 VERSION 文件保持一致；打包脚本以 VERSION 为准
local version = "0.2.1"

-- PenPlayer 宿主程序：Qt Quick 应用，解码交给 FFmpegPlayer QML 插件。
target("penplayer")
    set_kind("binary")
    add_rules("qt.quickapp")
    add_files("src/*.cpp")
    -- 带 Q_OBJECT 的头文件必须作为 add_files 交给 qt.moc 规则处理
    add_files("src/host.hpp", "src/mpv.hpp")
    add_headerfiles("src/*.hpp")
    add_includedirs("src")
    add_defines('PENPLAYER_VERSION="' .. version .. '"')
    add_frameworks("QtQuick", "QtQml", "QtGui", "QtCore")
    if is_plat("linux") then
        add_syslinks("pthread", "dl")
    end
