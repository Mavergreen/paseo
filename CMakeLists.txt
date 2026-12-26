cmake_minimum_required(VERSION 3.25)
project(MavericksPaseo LANGUAGES OBJC CXX)
find_package(MavericksShipyard REQUIRED)
set(MAVERICKS_REQUIRE_APPLECLANG OFF)
include(Mavericks)
include(MavericksCompatGuard)
include(MavericksSparkle)
enable_testing()

add_executable(sparkle-check tests/fixtures/sparkle-check.m)
target_compile_options(sparkle-check PRIVATE -fobjc-arc)
target_link_libraries(sparkle-check PRIVATE "-framework Cocoa")

if(NOT PASEO_VERSION)
  mavericks_resolve_version(PASEO_VERSION)
endif()
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS updater/ed25519_key.pub)
mavericks_add_updater_app(
  PRODUCT paseo
  PRODUCT_NAME "Mavericks Paseo"
  ALLOW_GENERIC
  VERSION "${PASEO_VERSION}"
  CONFIRM_TITLE "Mavericks Paseo updated"
  POST_UPDATE_HELPER "/usr/local/mavergreen/paseo/libexec/reopen"
  CONFIRM_BODY "Mavericks Paseo is ready to use.")
target_sources(${MAVERICKS_UPDATER_TARGET} PRIVATE updater/handoff.m)

set(inputs "${CMAKE_BINARY_DIR}/inputs")
set(runtimes "${CMAKE_BINARY_DIR}/runtimes")
set(scripts "${MAVERICKS_SHARED_DIR}/scripts")
file(GLOB pins CONFIGURE_DEPENDS components/*/version)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
  ${pins} UPSTREAM_VERSION build/fetch-inputs.sh build/fetch-inputs.py)
execute_process(
  COMMAND "${CMAKE_COMMAND}" -E env "SHIPYARD_SCRIPTS=${scripts}"
          sh build/fetch-inputs.sh "${inputs}"
  WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}"
  COMMAND_ERROR_IS_FATAL ANY)

include(build/node-pty.cmake)
set(host "${inputs}/converter/runtime/host")
add_custom_command(OUTPUT "${CMAKE_BINARY_DIR}/main.m"
  COMMAND node build/host-main.cjs "${host}/main.m" "${CMAKE_BINARY_DIR}/main.m"
  WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}"
  DEPENDS "${host}/main.m" build/host-main.cjs packaging/desktop.cjs VERBATIM)
add_custom_command(OUTPUT "${CMAKE_BINARY_DIR}/EHWindow.m" "${CMAKE_BINARY_DIR}/EHApp.m"
  COMMAND node build/host-window.cjs "${host}/EHWindow.m" "${CMAKE_BINARY_DIR}/EHWindow.m"
          "${host}/EHApp.m" "${CMAKE_BINARY_DIR}/EHApp.m"
  WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}"
  DEPENDS "${host}/EHApp.m" "${host}/EHWindow.m" build/host-window.cjs build/update-host.inc packaging/desktop.cjs VERBATIM)
add_executable(electron-webkit-host
  "${CMAKE_BINARY_DIR}/EHApp.m" "${host}/EHChannel.m" "${host}/EHProtocol.m"
  "${host}/EHWebKitVersion.m" "${CMAKE_BINARY_DIR}/EHWindow.m" "${CMAKE_BINARY_DIR}/main.m")
target_compile_definitions(electron-webkit-host PRIVATE
  PASEO_FAMILY_VERSION="${PASEO_VERSION}"
  PASEO_UPDATER_PATH="/Library/Application Support/Mavergreen/${MAVERICKS_UPDATER_TARGET}.app")
target_include_directories(electron-webkit-host PRIVATE "${host}" "${CMAKE_SOURCE_DIR}/build")
set_target_properties(electron-webkit-host PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${runtimes}")
target_compile_options(electron-webkit-host PRIVATE -fblocks -fno-objc-arc)
foreach(framework Cocoa WebKit Security IOKit Carbon QuartzCore ApplicationServices CoreServices)
  target_link_libraries(electron-webkit-host PRIVATE "-framework ${framework}")
endforeach()
mavericks_assert_binary_compatible(electron-webkit-host)
add_custom_target(paseo_runtimes ALL
  COMMAND "${CMAKE_COMMAND}" -E env "SHIPYARD_SCRIPTS=${scripts}"
          "NM=${CMAKE_NM}" "INSTALL_NAME_TOOL=${CMAKE_INSTALL_NAME_TOOL}" "PASEO_SDK=${CMAKE_OSX_SYSROOT}" sh build/runtimes.sh build "${inputs}" "${runtimes}"
  WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}" DEPENDS electron-webkit-host VERBATIM)
add_custom_target(paseo_app ALL
  COMMAND "${CMAKE_COMMAND}" -E env "SHIPYARD_SCRIPTS=${scripts}" "PASEO_VERSION=${PASEO_VERSION}" node build/assemble.cjs "${inputs}" "${runtimes}" "${CMAKE_BINARY_DIR}"
  WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}" DEPENDS paseo_runtimes pty spawn-helper VERBATIM)
add_test(NAME conversion_full COMMAND sh "${CMAKE_SOURCE_DIR}/tests/conversion-test.sh"
  "${inputs}" "${runtimes}" WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}")
add_test(NAME acp_fixture COMMAND sh "${CMAKE_SOURCE_DIR}/tests/test-lifecycle.sh")
foreach(test pins-bot release-vm version archive notices release-hold inputs runtime conversion offline app-region-shim)
  add_test(NAME "${test}" COMMAND sh "${CMAKE_SOURCE_DIR}/tests/${test}-test.sh"
    WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}")
endforeach()
foreach(test profile listeners)
  add_test(NAME "${test}" COMMAND sh "${CMAKE_SOURCE_DIR}/tests/${test}-test.sh"
    "${CMAKE_BINARY_DIR}/Mavericks Paseo.app" WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}")
endforeach()

add_test(NAME codex_release COMMAND sh "${CMAKE_SOURCE_DIR}/tests/codex-release.sh"
  "${CMAKE_BINARY_DIR}/Mavericks Paseo.app")
add_test(NAME attachment_bytes COMMAND sh "${CMAKE_SOURCE_DIR}/tests/attachment-bytes.sh"
  "${CMAKE_BINARY_DIR}/Mavericks Paseo.app")
find_program(HOST_NODE node REQUIRED NO_CMAKE_FIND_ROOT_PATH)
add_test(NAME host_node_trust COMMAND sh "${CMAKE_SOURCE_DIR}/tests/trust-test.sh" "${HOST_NODE}")
if(CMAKE_HOST_APPLE)
  execute_process(COMMAND sysctl -n hw.optional.arm64
    OUTPUT_VARIABLE host_arm64 OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
endif()
if(CMAKE_HOST_APPLE AND NOT host_arm64 STREQUAL "1")
  add_test(NAME packaged_node_trust COMMAND sh "${CMAKE_SOURCE_DIR}/tests/trust-test.sh" "${runtimes}/node")
endif()

add_test(NAME desktop_setup COMMAND sh "${CMAKE_SOURCE_DIR}/tests/test-desktop.sh"
  setup "${CMAKE_BINARY_DIR}/Mavericks Paseo.app" WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}")
add_test(NAME package COMMAND bats "${CMAKE_SOURCE_DIR}/tests/test_pkg.bats")
add_test(NAME updates COMMAND bats "${CMAKE_SOURCE_DIR}/tests/test_updates.bats")
set_tests_properties(updates PROPERTIES ENVIRONMENT "PASEO_INPUTS=${inputs}")
add_test(NAME renderer_updates COMMAND node "${CMAKE_SOURCE_DIR}/tests/desktop/update-renderer.cjs"
  "${CMAKE_BINARY_DIR}/Mavericks Paseo.app")
add_test(NAME navigation COMMAND sh "${CMAKE_SOURCE_DIR}/tests/navigation-test.sh" "${inputs}"
  WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}")
add_test(NAME assets COMMAND node "${CMAKE_SOURCE_DIR}/tests/desktop/assets.cjs")
add_test(NAME prerequisites COMMAND bats "${CMAKE_SOURCE_DIR}/tests/test_hooks.bats")

set_tests_properties(package archive prerequisites PROPERTIES ENVIRONMENT "SHIPYARD_SCRIPTS=${scripts}")
set_tests_properties(conversion_full PROPERTIES ENVIRONMENT "SHIPYARD_SCRIPTS=${scripts};PASEO_VERSION=${PASEO_VERSION}")
add_test(NAME launch_lease COMMAND node "${CMAKE_SOURCE_DIR}/tests/desktop/lease.cjs")
add_test(NAME update_handoff COMMAND node "${CMAKE_SOURCE_DIR}/tests/desktop/prepare-update.cjs")
