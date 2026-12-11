#!/usr/bin/env python3
"""Deterministic Xcode project generator for GlassPad (by 151kmh)."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent.parent


def stable_id(key: str) -> str:
    return hashlib.sha1(key.encode("utf-8")).hexdigest()[:24].upper()


def pbx_quote(value: str) -> str:
    if value == "":
        return '""'
    safe_chars = set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_./")
    if all(ch in safe_chars for ch in value):
        return value
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def collect_swift_files(root_dir: Path) -> list[Path]:
    if not root_dir.exists():
        return []
    return sorted(p for p in root_dir.rglob("*.swift") if p.is_file())


def format_settings(settings: dict[str, object], indent: str = "\t\t\t\t") -> str:
    lines: list[str] = []
    for k in sorted(settings.keys()):
        v = settings[k]
        if isinstance(v, list):
            lines.append(f"{indent}{pbx_quote(k)} = (")
            for item in v:
                lines.append(f"{indent}\t{pbx_quote(str(item))},")
            lines.append(f"{indent});")
        else:
            lines.append(f"{indent}{pbx_quote(k)} = {pbx_quote(str(v))};")
    return "\n".join(lines)


def main() -> None:
    app_sources = collect_swift_files(PROJECT_ROOT / "GlassPad" / "Sources")
    test_sources = collect_swift_files(PROJECT_ROOT / "GlassPadTests")

    xcodeproj_dir = PROJECT_ROOT / "GlassPad.xcodeproj"
    schemes_dir = xcodeproj_dir / "xcshareddata" / "xcschemes"
    xcodeproj_dir.mkdir(parents=True, exist_ok=True)
    schemes_dir.mkdir(parents=True, exist_ok=True)

    # Fixed IDs
    root_project_id = stable_id("PBXProject:GlassPad")
    main_group_id = stable_id("PBXGroup:Main")
    products_group_id = stable_id("PBXGroup:Products")
    frameworks_group_id = stable_id("PBXGroup:Frameworks")

    app_target_id = stable_id("PBXNativeTarget:GlassPad")
    launcher_target_id = stable_id("PBXNativeTarget:GlassPadLauncher")
    test_target_id = stable_id("PBXNativeTarget:GlassPadTests")

    app_product_ref_id = stable_id("PBXFileReference:GlassPad.app")
    launcher_product_ref_id = stable_id("PBXFileReference:GlassPad Launcher.app")
    test_product_ref_id = stable_id("PBXFileReference:GlassPadTests.xctest")

    app_sources_phase_id = stable_id("PBXSourcesBuildPhase:GlassPad")
    app_frameworks_phase_id = stable_id("PBXFrameworksBuildPhase:GlassPad")
    app_resources_phase_id = stable_id("PBXResourcesBuildPhase:GlassPad")
    app_embed_launcher_phase_id = stable_id("PBXCopyFilesBuildPhase:EmbedGlassPadLauncher")

    launcher_sources_phase_id = stable_id("PBXSourcesBuildPhase:GlassPadLauncher")
    launcher_frameworks_phase_id = stable_id("PBXFrameworksBuildPhase:GlassPadLauncher")
    launcher_resources_phase_id = stable_id("PBXResourcesBuildPhase:GlassPadLauncher")

    test_sources_phase_id = stable_id("PBXSourcesBuildPhase:GlassPadTests")
    test_frameworks_phase_id = stable_id("PBXFrameworksBuildPhase:GlassPadTests")
    test_resources_phase_id = stable_id("PBXResourcesBuildPhase:GlassPadTests")

    launcher_dep_id = stable_id("PBXTargetDependency:GlassPad->GlassPadLauncher")
    launcher_proxy_id = stable_id("PBXContainerItemProxy:GlassPad->GlassPadLauncher")
    test_dep_id = stable_id("PBXTargetDependency:GlassPadTests->GlassPad")
    test_proxy_id = stable_id("PBXContainerItemProxy:GlassPadTests->GlassPad")

    project_cfg_list_id = stable_id("XCConfigurationList:Project")
    app_cfg_list_id = stable_id("XCConfigurationList:GlassPad")
    launcher_cfg_list_id = stable_id("XCConfigurationList:GlassPadLauncher")
    test_cfg_list_id = stable_id("XCConfigurationList:GlassPadTests")

    proj_debug_id = stable_id("XCBuildConfiguration:Project:Debug")
    proj_release_id = stable_id("XCBuildConfiguration:Project:Release")
    app_debug_id = stable_id("XCBuildConfiguration:GlassPad:Debug")
    app_release_id = stable_id("XCBuildConfiguration:GlassPad:Release")
    launcher_debug_id = stable_id("XCBuildConfiguration:GlassPadLauncher:Debug")
    launcher_release_id = stable_id("XCBuildConfiguration:GlassPadLauncher:Release")
    test_debug_id = stable_id("XCBuildConfiguration:GlassPadTests:Debug")
    test_release_id = stable_id("XCBuildConfiguration:GlassPadTests:Release")

    file_refs: list[tuple[str, str, str, str, str]] = []  # (id, name, path, fileType, sourceTree)
    build_files: list[tuple[str, str, str]] = []  # (buildFileId, fileRefId, comment)
    groups: dict[str, dict[str, object]] = {}  # groupId -> {name, path, children: [id], comments: {id: str}}

    def ensure_group(group_key: str, name: str, rel_path: str | None = None) -> str:
        gid = stable_id(f"PBXGroup:{group_key}")
        if gid not in groups:
            groups[gid] = {
                "name": name,
                "path": rel_path,
                "children": [],
                "comments": {},
            }
        return gid

    def add_to_group(parent_id: str, child_id: str, comment: str) -> None:
        children: list[str] = groups[parent_id]["children"]  # type: ignore[assignment]
        if child_id not in children:
            children.append(child_id)
            groups[parent_id]["comments"][child_id] = comment  # type: ignore[index]

    # Top-level groups
    groups[main_group_id] = {"name": None, "path": None, "children": [], "comments": {}}
    groups[products_group_id] = {"name": "Products", "path": None, "children": [app_product_ref_id, launcher_product_ref_id, test_product_ref_id], "comments": {
        app_product_ref_id: "GlassPad.app",
        launcher_product_ref_id: "GlassPad Launcher.app",
        test_product_ref_id: "GlassPadTests.xctest",
    }}
    groups[frameworks_group_id] = {"name": "Frameworks", "path": None, "children": [], "comments": {}}

    glasspad_group_id = ensure_group("GlassPad", "GlassPad", "GlassPad")
    sources_group_id = ensure_group("GlassPad/Sources", "Sources", "Sources")
    resources_group_id = ensure_group("GlassPad/Resources", "Resources", "Resources")
    shortcut_group_id = ensure_group("GlassPadShortcut", "GlassPadShortcut", "GlassPadShortcut")
    tests_group_id = ensure_group("GlassPadTests", "GlassPadTests", "GlassPadTests")

    add_to_group(main_group_id, glasspad_group_id, "GlassPad")
    add_to_group(main_group_id, shortcut_group_id, "GlassPadShortcut")
    add_to_group(main_group_id, tests_group_id, "GlassPadTests")
    add_to_group(main_group_id, frameworks_group_id, "Frameworks")
    add_to_group(main_group_id, products_group_id, "Products")

    add_to_group(glasspad_group_id, sources_group_id, "Sources")
    add_to_group(glasspad_group_id, resources_group_id, "Resources")

    # Add Swift source files for GlassPad
    app_source_build_ids: list[tuple[str, str]] = []
    for src in app_sources:
        rel_from_sources = src.relative_to(PROJECT_ROOT / "GlassPad" / "Sources")
        parent_gid = sources_group_id
        acc = "GlassPad/Sources"
        for part in rel_from_sources.parts[:-1]:
            acc = f"{acc}/{part}"
            child_gid = ensure_group(acc, part, part)
            add_to_group(parent_gid, child_gid, part)
            parent_gid = child_gid

        rel_str = src.relative_to(PROJECT_ROOT).as_posix()
        fref_id = stable_id(f"PBXFileReference:{rel_str}")
        bf_id = stable_id(f"PBXBuildFile:GlassPad:{rel_str}")
        file_refs.append((fref_id, src.name, src.name, "sourcecode.swift", "<group>"))
        build_files.append((bf_id, fref_id, f"{src.name} in Sources"))
        app_source_build_ids.append((bf_id, f"{src.name} in Sources"))
        add_to_group(parent_gid, fref_id, src.name)

    # Add Swift source files for GlassPadTests
    test_source_build_ids: list[tuple[str, str]] = []
    for src in test_sources:
        rel_from_tests = src.relative_to(PROJECT_ROOT / "GlassPadTests")
        parent_gid = tests_group_id
        acc = "GlassPadTests"
        for part in rel_from_tests.parts[:-1]:
            acc = f"{acc}/{part}"
            child_gid = ensure_group(acc, part, part)
            add_to_group(parent_gid, child_gid, part)
            parent_gid = child_gid

        rel_str = src.relative_to(PROJECT_ROOT).as_posix()
        fref_id = stable_id(f"PBXFileReference:{rel_str}")
        bf_id = stable_id(f"PBXBuildFile:GlassPadTests:{rel_str}")
        file_refs.append((fref_id, src.name, src.name, "sourcecode.swift", "<group>"))
        build_files.append((bf_id, fref_id, f"{src.name} in Sources"))
        test_source_build_ids.append((bf_id, f"{src.name} in Sources"))
        add_to_group(parent_gid, fref_id, src.name)

    # Resources
    assets_ref_id = stable_id("PBXFileReference:GlassPad/Resources/Assets.xcassets")
    assets_bf_id = stable_id("PBXBuildFile:GlassPad:Assets.xcassets")
    launcher_assets_bf_id = stable_id("PBXBuildFile:GlassPadLauncher:Assets.xcassets")
    file_refs.append((assets_ref_id, "Assets.xcassets", "Assets.xcassets", "folder.assetcatalog", "<group>"))
    build_files.append((assets_bf_id, assets_ref_id, "Assets.xcassets in Resources"))
    build_files.append((launcher_assets_bf_id, assets_ref_id, "Assets.xcassets in Resources"))
    add_to_group(resources_group_id, assets_ref_id, "Assets.xcassets")

    shortcut_main_ref_id = stable_id("PBXFileReference:GlassPadShortcut/main.swift")
    shortcut_main_bf_id = stable_id("PBXBuildFile:GlassPadLauncher:main.swift")
    file_refs.append((shortcut_main_ref_id, "main.swift", "main.swift", "sourcecode.swift", "<group>"))
    build_files.append((shortcut_main_bf_id, shortcut_main_ref_id, "main.swift in Sources"))
    add_to_group(shortcut_group_id, shortcut_main_ref_id, "main.swift")

    shortcut_plist_ref_id = stable_id("PBXFileReference:GlassPadShortcut/Info.plist")
    file_refs.append((shortcut_plist_ref_id, "Info.plist", "Info.plist", "text.plist.xml", "<group>"))
    add_to_group(shortcut_group_id, shortcut_plist_ref_id, "Info.plist")

    embed_launcher_bf_id = stable_id("PBXBuildFile:GlassPad:EmbedGlassPadLauncher")

    info_plist_ref_id = stable_id("PBXFileReference:GlassPad/Resources/Info.plist")
    file_refs.append((info_plist_ref_id, "Info.plist", "Info.plist", "text.plist.xml", "<group>"))
    add_to_group(resources_group_id, info_plist_ref_id, "Info.plist")

    entitlements_ref_id = stable_id("PBXFileReference:GlassPad/Resources/GlassPad.entitlements")
    file_refs.append((entitlements_ref_id, "GlassPad.entitlements", "GlassPad.entitlements", "text.plist.entitlements", "<group>"))
    add_to_group(resources_group_id, entitlements_ref_id, "GlassPad.entitlements")

    # System Frameworks
    frameworks = [
        "AppIntents",
        "AppKit",
        "ApplicationServices",
        "SwiftUI",
        "Carbon",
        "CoreServices",
        "IOKit",
        "ServiceManagement",
        "UniformTypeIdentifiers",
    ]
    app_framework_build_ids: list[tuple[str, str]] = []
    for fw in frameworks:
        fw_name = f"{fw}.framework"
        fw_path = f"System/Library/Frameworks/{fw_name}"
        fref_id = stable_id(f"PBXFileReference:Framework:{fw_name}")
        bf_id = stable_id(f"PBXBuildFile:Framework:{fw_name}")
        file_refs.append((fref_id, fw_name, fw_path, "wrapper.framework", "SDKROOT"))
        build_files.append((bf_id, fref_id, f"{fw_name} in Frameworks"))
        app_framework_build_ids.append((bf_id, f"{fw_name} in Frameworks"))
        add_to_group(frameworks_group_id, fref_id, fw_name)

    # Build Configurations
    common_project_settings: dict[str, object] = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ANALYZER_NONNULL": "YES",
        "CLANG_ANALYZER_NUMBER_OBJECT_CONVERSION": "YES_AGGRESSIVE",
        "CLANG_CXX_LANGUAGE_STANDARD": "gnu++20",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "CLANG_ENABLE_OBJC_WEAK": "YES",
        "CLANG_WARN_BLOCK_CAPTURE_AUTORELEASING": "YES",
        "CLANG_WARN_BOOL_CONVERSION": "YES",
        "CLANG_WARN_COMMA": "YES",
        "CLANG_WARN_CONSTANT_CONVERSION": "YES",
        "CLANG_WARN_DEPRECATED_OBJC_IMPLEMENTATIONS": "YES",
        "CLANG_WARN_DIRECT_OBJC_USAGE": "YES_ERROR",
        "CLANG_WARN_DOCUMENTATION_COMMENTS": "YES",
        "CLANG_WARN_EMPTY_BODY": "YES",
        "CLANG_WARN_ENUM_CONVERSION": "YES",
        "CLANG_WARN_INFINITE_RECURSION": "YES",
        "CLANG_WARN_INT_CONVERSION": "YES",
        "CLANG_WARN_NON_LITERAL_NULL_CONVERSION": "YES",
        "CLANG_WARN_OBJC_IMPLICIT_RETAIN_SELF": "YES",
        "CLANG_WARN_OBJC_LITERAL_CONVERSION": "YES",
        "CLANG_WARN_OBJC_ROOT_CLASS": "YES_ERROR",
        "CLANG_WARN_QUOTED_INCLUDE_IN_FRAMEWORK_HEADER": "YES",
        "CLANG_WARN_RANGE_LOOP_ANALYSIS": "YES",
        "CLANG_WARN_STRICT_PROTOTYPES": "YES",
        "CLANG_WARN_SUSPICIOUS_MOVE": "YES",
        "CLANG_WARN_UNGUARDED_AVAILABILITY": "YES_AGGRESSIVE",
        "CLANG_WARN_UNREACHABLE_CODE": "YES",
        "CLANG_WARN__DUPLICATE_METHOD_MATCH": "YES",
        "COPY_PHASE_STRIP": "NO",
        "DEAD_CODE_STRIPPING": "YES",
        "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        "GCC_C_LANGUAGE_STANDARD": "gnu17",
        "GCC_NO_COMMON_BLOCKS": "YES",
        "GCC_WARN_64_TO_32_BIT_CONVERSION": "YES",
        "GCC_WARN_ABOUT_RETURN_TYPE": "YES_ERROR",
        "GCC_WARN_UNDECLARED_SELECTOR": "YES",
        "GCC_WARN_UNINITIALIZED_AUTOS": "YES_AGGRESSIVE",
        "GCC_WARN_UNUSED_FUNCTION": "YES",
        "GCC_WARN_UNUSED_VARIABLE": "YES",
        "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
        "MACOSX_DEPLOYMENT_TARGET": "14.0",
        "SDKROOT": "macosx",
        "STRING_CATALOG_GENERATE_SYMBOLS": "YES",
        "SWIFT_VERSION": "6.0",
        "SWIFT_STRICT_CONCURRENCY": "complete",
    }

    proj_debug_settings = {
        **common_project_settings,
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "GCC_DYNAMIC_NO_PIC": "NO",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
        "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
        "ONLY_ACTIVE_ARCH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    }

    proj_release_settings = {
        **common_project_settings,
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": "NO",
        "MTL_ENABLE_DEBUG_INFO": "NO",
        "ONLY_ACTIVE_ARCH": "NO",
        "SWIFT_COMPILATION_MODE": "wholemodule",
    }

    common_app_settings: dict[str, object] = {
        "ARCHS": "arm64 x86_64",
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_ENTITLEMENTS": "GlassPad/Resources/GlassPad.entitlements",
        "CODE_SIGN_IDENTITY": "-",
        "CODE_SIGN_STYLE": "Manual",
        "COMBINE_HIDPI_IMAGES": "YES",
        "CURRENT_PROJECT_VERSION": "22",
        "DEVELOPMENT_LANGUAGE": "en",
        "ENABLE_HARDENED_RUNTIME": "YES",
        "INFOPLIST_FILE": "GlassPad/Resources/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks"],
        "MARKETING_VERSION": "1.3.6",
        "OTHER_LDFLAGS": ["-lsqlite3"],
        "PRODUCT_BUNDLE_IDENTIFIER": "com.151kmh.GlassPad",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SWIFT_EMIT_LOC_STRINGS": "YES",
    }

    common_launcher_settings: dict[str, object] = {
        "ARCHS": "arm64 x86_64",
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_ENTITLEMENTS": "GlassPad/Resources/GlassPad.entitlements",
        "CODE_SIGN_IDENTITY": "-",
        "CODE_SIGN_STYLE": "Manual",
        "COMBINE_HIDPI_IMAGES": "YES",
        "CURRENT_PROJECT_VERSION": "22",
        "DEVELOPMENT_LANGUAGE": "en",
        "ENABLE_HARDENED_RUNTIME": "YES",
        "INFOPLIST_FILE": "GlassPadShortcut/Info.plist",
        "MARKETING_VERSION": "1.3.6",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.151kmh.GlassPad.Launcher",
        "PRODUCT_NAME": "GlassPad Launcher",
        "SKIP_INSTALL": "YES",
    }

    common_test_settings: dict[str, object] = {
        "ARCHS": "arm64 x86_64",
        "BUNDLE_LOADER": "$(TEST_HOST)",
        "CODE_SIGN_IDENTITY": "-",
        "CODE_SIGN_STYLE": "Manual",
        "CURRENT_PROJECT_VERSION": "22",
        "GENERATE_INFOPLIST_FILE": "YES",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/../Frameworks", "@loader_path/../Frameworks"],
        "MARKETING_VERSION": "1.3.6",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.151kmh.GlassPadTests",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/GlassPad.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/GlassPad",
    }

    # Assemble pbxproj
    lines: list[str] = [
        "// !$*UTF8*$!",
        "{",
        "\tarchiveVersion = 1;",
        "\tclasses = {",
        "\t};",
        "\tobjectVersion = 56;",
        "\tobjects = {",
        "",
        "/* Begin PBXBuildFile section */",
    ]
    for bf_id, fref_id, comment in build_files:
        lines.append(f"\t\t{bf_id} /* {comment} */ = {{isa = PBXBuildFile; fileRef = {fref_id}; }};")
    lines.append(f"\t\t{embed_launcher_bf_id} /* GlassPad Launcher.app in Embed Dock Launcher Shortcut */ = {{isa = PBXBuildFile; fileRef = {launcher_product_ref_id}; settings = {{ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, ); }}; }};")
    lines += [
        "/* End PBXBuildFile section */",
        "",
        "/* Begin PBXContainerItemProxy section */",
        f"\t\t{launcher_proxy_id} /* PBXContainerItemProxy */ = {{",
        "\t\t\tisa = PBXContainerItemProxy;",
        f"\t\t\tcontainerPortal = {root_project_id} /* Project object */;",
        "\t\t\tproxyType = 1;",
        f"\t\t\tremoteGlobalIDString = {launcher_target_id};",
        "\t\t\tremoteInfo = GlassPadLauncher;",
        "\t\t};",
        f"\t\t{test_proxy_id} /* PBXContainerItemProxy */ = {{",
        "\t\t\tisa = PBXContainerItemProxy;",
        f"\t\t\tcontainerPortal = {root_project_id} /* Project object */;",
        "\t\t\tproxyType = 1;",
        f"\t\t\tremoteGlobalIDString = {app_target_id};",
        "\t\t\tremoteInfo = GlassPad;",
        "\t\t};",
        "/* End PBXContainerItemProxy section */",
        "",
        "/* Begin PBXCopyFilesBuildPhase section */",
        f"\t\t{app_embed_launcher_phase_id} /* Embed Dock Launcher Shortcut */ = {{",
        "\t\t\tisa = PBXCopyFilesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tdstPath = Contents/Library;",
        "\t\t\tdstSubfolderSpec = 1;",
        "\t\t\tfiles = (",
        f"\t\t\t\t{embed_launcher_bf_id} /* GlassPad Launcher.app in Embed Dock Launcher Shortcut */,",
        "\t\t\t);",
        "\t\t\tname = \"Embed Dock Launcher Shortcut\";",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        "/* End PBXCopyFilesBuildPhase section */",
        "",
        "/* Begin PBXFileReference section */",
        f"\t\t{app_product_ref_id} /* GlassPad.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = GlassPad.app; sourceTree = BUILT_PRODUCTS_DIR; }};",
        f"\t\t{launcher_product_ref_id} /* GlassPad Launcher.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = \"GlassPad Launcher.app\"; sourceTree = BUILT_PRODUCTS_DIR; }};",
        f"\t\t{test_product_ref_id} /* GlassPadTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = GlassPadTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};",
    ]
    for fref_id, name, path, ftype, stree in file_refs:
        lines.append(
            f"\t\t{fref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; name = {pbx_quote(name)}; path = {pbx_quote(path)}; sourceTree = {pbx_quote(stree)}; }};"
        )
    lines += [
        "/* End PBXFileReference section */",
        "",
        "/* Begin PBXFrameworksBuildPhase section */",
        f"\t\t{app_frameworks_phase_id} /* Frameworks */ = {{",
        "\t\t\tisa = PBXFrameworksBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
    ]
    for bf_id, comment in app_framework_build_ids:
        lines.append(f"\t\t\t\t{bf_id} /* {comment} */,")
    lines += [
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{test_frameworks_phase_id} /* Frameworks */ = {{",
        "\t\t\tisa = PBXFrameworksBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{launcher_frameworks_phase_id} /* Frameworks */ = {{",
        "\t\t\tisa = PBXFrameworksBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        "/* End PBXFrameworksBuildPhase section */",
        "",
        "/* Begin PBXGroup section */",
    ]
    for gid, gdata in groups.items():
        gname = gdata["name"]
        gpath = gdata["path"]
        children: list[str] = gdata["children"]  # type: ignore[assignment]
        comments: dict[str, str] = gdata["comments"]  # type: ignore[assignment]
        label = gname if gname else "MainGroup"
        lines.append(f"\t\t{gid} /* {label} */ = {{")
        lines.append("\t\t\tisa = PBXGroup;")
        lines.append("\t\t\tchildren = (")
        for cid in children:
            lines.append(f"\t\t\t\t{cid} /* {comments.get(cid, cid)} */,")
        lines.append("\t\t\t);")
        if gname:
            lines.append(f"\t\t\tname = {pbx_quote(str(gname))};")
        if gpath:
            lines.append(f"\t\t\tpath = {pbx_quote(str(gpath))};")
        lines.append("\t\t\tsourceTree = \"<group>\";")
        lines.append("\t\t};")
    lines += [
        "/* End PBXGroup section */",
        "",
        "/* Begin PBXNativeTarget section */",
        f"\t\t{app_target_id} /* GlassPad */ = {{",
        "\t\t\tisa = PBXNativeTarget;",
        f"\t\t\tbuildConfigurationList = {app_cfg_list_id} /* Build configuration list for PBXNativeTarget \"GlassPad\" */;",
        "\t\t\tbuildPhases = (",
        f"\t\t\t\t{app_sources_phase_id} /* Sources */,",
        f"\t\t\t\t{app_frameworks_phase_id} /* Frameworks */,",
        f"\t\t\t\t{app_resources_phase_id} /* Resources */,",
        f"\t\t\t\t{app_embed_launcher_phase_id} /* Embed Dock Launcher Shortcut */,",
        "\t\t\t);",
        "\t\t\tbuildRules = (",
        "\t\t\t);",
        "\t\t\tdependencies = (",
        f"\t\t\t\t{launcher_dep_id} /* PBXTargetDependency */,",
        "\t\t\t);",
        "\t\t\tname = GlassPad;",
        "\t\t\tproductName = GlassPad;",
        f"\t\t\tproductReference = {app_product_ref_id} /* GlassPad.app */;",
        "\t\t\tproductType = \"com.apple.product-type.application\";",
        "\t\t};",
        f"\t\t{launcher_target_id} /* GlassPadLauncher */ = {{",
        "\t\t\tisa = PBXNativeTarget;",
        f"\t\t\tbuildConfigurationList = {launcher_cfg_list_id} /* Build configuration list for PBXNativeTarget \"GlassPadLauncher\" */;",
        "\t\t\tbuildPhases = (",
        f"\t\t\t\t{launcher_sources_phase_id} /* Sources */,",
        f"\t\t\t\t{launcher_frameworks_phase_id} /* Frameworks */,",
        f"\t\t\t\t{launcher_resources_phase_id} /* Resources */,",
        "\t\t\t);",
        "\t\t\tbuildRules = (",
        "\t\t\t);",
        "\t\t\tdependencies = (",
        "\t\t\t);",
        "\t\t\tname = GlassPadLauncher;",
        "\t\t\tproductName = \"GlassPad Launcher\";",
        f"\t\t\tproductReference = {launcher_product_ref_id} /* GlassPad Launcher.app */;",
        "\t\t\tproductType = \"com.apple.product-type.application\";",
        "\t\t};",
        f"\t\t{test_target_id} /* GlassPadTests */ = {{",
        "\t\t\tisa = PBXNativeTarget;",
        f"\t\t\tbuildConfigurationList = {test_cfg_list_id} /* Build configuration list for PBXNativeTarget \"GlassPadTests\" */;",
        "\t\t\tbuildPhases = (",
        f"\t\t\t\t{test_sources_phase_id} /* Sources */,",
        f"\t\t\t\t{test_frameworks_phase_id} /* Frameworks */,",
        f"\t\t\t\t{test_resources_phase_id} /* Resources */,",
        "\t\t\t);",
        "\t\t\tbuildRules = (",
        "\t\t\t);",
        "\t\t\tdependencies = (",
        f"\t\t\t\t{test_dep_id} /* PBXTargetDependency */,",
        "\t\t\t);",
        "\t\t\tname = GlassPadTests;",
        "\t\t\tproductName = GlassPadTests;",
        f"\t\t\tproductReference = {test_product_ref_id} /* GlassPadTests.xctest */;",
        "\t\t\tproductType = \"com.apple.product-type.bundle.unit-test\";",
        "\t\t};",
        "/* End PBXNativeTarget section */",
        "",
        "/* Begin PBXProject section */",
        f"\t\t{root_project_id} /* Project object */ = {{",
        "\t\t\tisa = PBXProject;",
        "\t\t\tattributes = {",
        "\t\t\t\tBuildIndependentTargetsInParallel = 1;",
        "\t\t\t\tLastSwiftUpdateCheck = 2720;",
        "\t\t\t\tLastUpgradeCheck = 2720;",
        "\t\t\t\tTargetAttributes = {",
        f"\t\t\t\t\t{app_target_id} = {{",
        "\t\t\t\t\t\tCreatedOnToolsVersion = 27.2;",
        "\t\t\t\t\t};",
        f"\t\t\t\t\t{launcher_target_id} = {{",
        "\t\t\t\t\t\tCreatedOnToolsVersion = 27.2;",
        "\t\t\t\t\t};",
        f"\t\t\t\t\t{test_target_id} = {{",
        "\t\t\t\t\t\tCreatedOnToolsVersion = 27.2;",
        f"\t\t\t\t\t\tTestTargetID = {app_target_id};",
        "\t\t\t\t\t};",
        "\t\t\t\t};",
        "\t\t\t};",
        f"\t\t\tbuildConfigurationList = {project_cfg_list_id} /* Build configuration list for PBXProject \"GlassPad\" */;",
        "\t\t\tcompatibilityVersion = \"Xcode 14.0\";",
        "\t\t\tdevelopmentRegion = en;",
        "\t\t\thasScannedForEncodings = 0;",
        "\t\t\tknownRegions = (",
        "\t\t\t\ten,",
        "\t\t\t\tBase,",
        "\t\t\t);",
        f"\t\t\tmainGroup = {main_group_id};",
        f"\t\t\tproductRefGroup = {products_group_id} /* Products */;",
        "\t\t\tprojectDirPath = \"\";",
        "\t\t\tprojectRoot = \"\";",
        "\t\t\ttargets = (",
        f"\t\t\t\t{app_target_id} /* GlassPad */,",
        f"\t\t\t\t{launcher_target_id} /* GlassPadLauncher */,",
        f"\t\t\t\t{test_target_id} /* GlassPadTests */,",
        "\t\t\t);",
        "\t\t};",
        "/* End PBXProject section */",
        "",
        "/* Begin PBXResourcesBuildPhase section */",
        f"\t\t{app_resources_phase_id} /* Resources */ = {{",
        "\t\t\tisa = PBXResourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        f"\t\t\t\t{assets_bf_id} /* Assets.xcassets in Resources */,",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{launcher_resources_phase_id} /* Resources */ = {{",
        "\t\t\tisa = PBXResourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        f"\t\t\t\t{launcher_assets_bf_id} /* Assets.xcassets in Resources */,",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{test_resources_phase_id} /* Resources */ = {{",
        "\t\t\tisa = PBXResourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        "/* End PBXResourcesBuildPhase section */",
        "",
        "/* Begin PBXSourcesBuildPhase section */",
        f"\t\t{app_sources_phase_id} /* Sources */ = {{",
        "\t\t\tisa = PBXSourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
    ]
    for bf_id, comment in app_source_build_ids:
        lines.append(f"\t\t\t\t{bf_id} /* {comment} */,")
    lines += [
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{launcher_sources_phase_id} /* Sources */ = {{",
        "\t\t\tisa = PBXSourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
        f"\t\t\t\t{shortcut_main_bf_id} /* main.swift in Sources */,",
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        f"\t\t{test_sources_phase_id} /* Sources */ = {{",
        "\t\t\tisa = PBXSourcesBuildPhase;",
        "\t\t\tbuildActionMask = 2147483647;",
        "\t\t\tfiles = (",
    ]
    for bf_id, comment in test_source_build_ids:
        lines.append(f"\t\t\t\t{bf_id} /* {comment} */,")
    lines += [
        "\t\t\t);",
        "\t\t\trunOnlyForDeploymentPostprocessing = 0;",
        "\t\t};",
        "/* End PBXSourcesBuildPhase section */",
        "",
        "/* Begin PBXTargetDependency section */",
        f"\t\t{launcher_dep_id} /* PBXTargetDependency */ = {{",
        "\t\t\tisa = PBXTargetDependency;",
        f"\t\t\ttarget = {launcher_target_id} /* GlassPadLauncher */;",
        f"\t\t\ttargetProxy = {launcher_proxy_id} /* PBXContainerItemProxy */;",
        "\t\t};",
        f"\t\t{test_dep_id} /* PBXTargetDependency */ = {{",
        "\t\t\tisa = PBXTargetDependency;",
        f"\t\t\ttarget = {app_target_id} /* GlassPad */;",
        f"\t\t\ttargetProxy = {test_proxy_id} /* PBXContainerItemProxy */;",
        "\t\t};",
        "/* End PBXTargetDependency section */",
        "",
        "/* Begin XCBuildConfiguration section */",
        f"\t\t{proj_debug_id} /* Debug */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        format_settings(proj_debug_settings),
        "\t\t\t};",
        "\t\t\tname = Debug;",
        "\t\t};",
        f"\t\t{proj_release_id} /* Release */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        format_settings(proj_release_settings),
        "\t\t\t};",
        "\t\t\tname = Release;",
        "\t\t};",
        f"\t\t{app_debug_id} /* Debug */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        format_settings(common_app_settings),
        "\t\t\t};",
        "\t\t\tname = Debug;",
        "\t\t};",
        f"\t\t{app_release_id} /* Release */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        format_settings(common_app_settings),
        "\t\t\t};",
        "\t\t\tname = Release;",
        "\t\t};",
        f"\t\t{launcher_debug_id} /* Debug */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        format_settings(common_launcher_settings),
        "\t\t\t};",
        "\t\t\tname = Debug;",
        "\t\t};",
        f"\t\t{launcher_release_id} /* Release */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        format_settings(common_launcher_settings),
        "\t\t\t};",
        "\t\t\tname = Release;",
        "\t\t};",
        f"\t\t{test_debug_id} /* Debug */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        format_settings(common_test_settings),
        "\t\t\t};",
        "\t\t\tname = Debug;",
        "\t\t};",
        f"\t\t{test_release_id} /* Release */ = {{",
        "\t\t\tisa = XCBuildConfiguration;",
        "\t\t\tbuildSettings = {",
        format_settings(common_test_settings),
        "\t\t\t};",
        "\t\t\tname = Release;",
        "\t\t};",
        "/* End XCBuildConfiguration section */",
        "",
        "/* Begin XCConfigurationList section */",
        f"\t\t{project_cfg_list_id} /* Build configuration list for PBXProject \"GlassPad\" */ = {{",
        "\t\t\tisa = XCConfigurationList;",
        "\t\t\tbuildConfigurations = (",
        f"\t\t\t\t{proj_debug_id} /* Debug */,",
        f"\t\t\t\t{proj_release_id} /* Release */,",
        "\t\t\t);",
        "\t\t\tdefaultConfigurationIsVisible = 0;",
        "\t\t\tdefaultConfigurationName = Release;",
        "\t\t};",
        f"\t\t{app_cfg_list_id} /* Build configuration list for PBXNativeTarget \"GlassPad\" */ = {{",
        "\t\t\tisa = XCConfigurationList;",
        "\t\t\tbuildConfigurations = (",
        f"\t\t\t\t{app_debug_id} /* Debug */,",
        f"\t\t\t\t{app_release_id} /* Release */,",
        "\t\t\t);",
        "\t\t\tdefaultConfigurationIsVisible = 0;",
        "\t\t\tdefaultConfigurationName = Release;",
        "\t\t};",
        f"\t\t{launcher_cfg_list_id} /* Build configuration list for PBXNativeTarget \"GlassPadLauncher\" */ = {{",
        "\t\t\tisa = XCConfigurationList;",
        "\t\t\tbuildConfigurations = (",
        f"\t\t\t\t{launcher_debug_id} /* Debug */,",
        f"\t\t\t\t{launcher_release_id} /* Release */,",
        "\t\t\t);",
        "\t\t\tdefaultConfigurationIsVisible = 0;",
        "\t\t\tdefaultConfigurationName = Release;",
        "\t\t};",
        f"\t\t{test_cfg_list_id} /* Build configuration list for PBXNativeTarget \"GlassPadTests\" */ = {{",
        "\t\t\tisa = XCConfigurationList;",
        "\t\t\tbuildConfigurations = (",
        f"\t\t\t\t{test_debug_id} /* Debug */,",
        f"\t\t\t\t{test_release_id} /* Release */,",
        "\t\t\t);",
        "\t\t\tdefaultConfigurationIsVisible = 0;",
        "\t\t\tdefaultConfigurationName = Release;",
        "\t\t};",
        "/* End XCConfigurationList section */",
        "\t};",
        f"\trootObject = {root_project_id} /* Project object */;",
        "}",
        "",
    ]

    pbxproj_path = xcodeproj_dir / "project.pbxproj"
    pbxproj_path.write_text("\n".join(lines), encoding="utf-8")

    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "2720"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES"
      buildArchitectures = "Automatic">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "GlassPad.app"
               BlueprintName = "GlassPad"
               ReferencedContainer = "container:GlassPad.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES"
      shouldAutocreateTestPlan = "YES">
      <Testables>
         <TestableReference
            skipped = "NO"
            parallelizable = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{test_target_id}"
               BuildableName = "GlassPadTests.xctest"
               BlueprintName = "GlassPadTests"
               ReferencedContainer = "container:GlassPad.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "GlassPad.app"
            BlueprintName = "GlassPad"
            ReferencedContainer = "container:GlassPad.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "GlassPad.app"
            BlueprintName = "GlassPad"
            ReferencedContainer = "container:GlassPad.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    (schemes_dir / "GlassPad.xcscheme").write_text(scheme_xml, encoding="utf-8")
    print(f"Generated {pbxproj_path} with {len(app_sources)} app files and {len(test_sources)} test files.")


if __name__ == "__main__":
    main()
