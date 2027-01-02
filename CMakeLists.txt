cmake_minimum_required(VERSION 3.10.0)

# Set project name and languge.
project(qwprogs C)

include(CheckCCompilerFlag)

set(CMAKE_COLOR_DIAGNOSTICS ON)

# CMake option for bot support, we check it below and add C preprocessor directive if required.
option(BOT_SUPPORT "Build with bot support" ON)
# Option for FTE extensions. We also have some basic support for FTE which does not controlled by this setting.
# This is en example and extensions unused for now, so its turned off by default. Also turning it ON makes binary incompatibe with MVDSV.
option(FTESV "Build with FTE extensions support" OFF)
# CSQC support: the client-side QuakeC (csprogs.dat) that predicts weapons, and sv_antilag 1, KTX's own lag
# compensation, which is only offered together with it. Building csprogs.dat needs fteqcc, see cmake/fteqcc.cmake.
option(CSQC_SUPPORT "Build with CSQC support (csprogs.dat and sv_antilag 1)" ON)
# csprogs.dat is the same file whatever the mod is built for, so a build that gets it from elsewhere can leave it
# out, and then needs no fteqcc. The csprogs target alone builds it without building the mod.
option(BUILD_CSPROGS "Compile csprogs.dat in this build, which needs fteqcc" ON)
# Build with AddressSanitizer and UndefinedBehaviorSanitizer, for debugging only.
option(SANITIZE "Build with -fsanitize=address,undefined" OFF)
option(KTX_WARNINGS_AS_ERRORS "Treat KTX build warnings as errors" "$ENV{KTX_WARNINGS_AS_ERRORS}")

# Short git commit of the build, empty when neither git nor GitHub Actions knows it.
execute_process(COMMAND git rev-parse --short=8 HEAD
	WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
	OUTPUT_VARIABLE GIT_COMMIT
	OUTPUT_STRIP_TRAILING_WHITESPACE
	ERROR_QUIET
	)
# The CI build has no git checkout, only the files.
if("${GIT_COMMIT}" STREQUAL "" AND DEFINED ENV{GITHUB_SHA})
	string(SUBSTRING "$ENV{GITHUB_SHA}" 0 8 GIT_COMMIT)
endif()
# Read the commit again when HEAD moves.
if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/.git/logs/HEAD")
	set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/.git/logs/HEAD")
endif()

# Apply to qwprogs and the bundled q3asm. The external tools build separately.
if(KTX_WARNINGS_AS_ERRORS)
	if(CMAKE_VERSION VERSION_GREATER_EQUAL 3.24)
		set(CMAKE_COMPILE_WARNING_AS_ERROR ON)
	elseif(MSVC)
		add_compile_options(/WX)
	else()
		add_compile_options(-Werror)
	endif()
	if(CMAKE_VERSION VERSION_GREATER_EQUAL 4.0)
		set(CMAKE_LINK_WARNING_AS_ERROR ON)
	endif()
endif()

# Set where sources located.
set(DIR_SRC "src")

# Set variables with different source lists for native or QVM library:

# g_syscalls.asm is a mapping between trap name and trap number, used by QVM library (it is q3asm code).
set(SRC_VM_SYSCALL "g_syscalls.asm")
# Sources for QVM library.
set(SRC_VM
	"${DIR_SRC}/bg_lib.c"
	)
# Sources for native library.
set(SRC_NATIVE
	"${DIR_SRC}/g_syscalls.c"
	"${DIR_SRC}/native_lib.c"
	)
# Common sources for native and QVM.
set(SRC_COMMON
	"${DIR_SRC}/g_main.c" # WARNING: should be first in list for QVM, since it contains vmMain().
	"${DIR_SRC}/admin.c"
	"${DIR_SRC}/antilag.c"
	"${DIR_SRC}/arena.c"
	"${DIR_SRC}/bot_aim.c"
	"${DIR_SRC}/bot_blocked.c"
	"${DIR_SRC}/bot_botenemy.c"
	"${DIR_SRC}/bot_botgoals.c"
	"${DIR_SRC}/bot_bothazd.c"
	"${DIR_SRC}/bot_bothelp.c"
	"${DIR_SRC}/bot_botimp.c"
	"${DIR_SRC}/bot_botjump.c"
	"${DIR_SRC}/bot_botpath.c"
	"${DIR_SRC}/bot_botphys.c"
	"${DIR_SRC}/bot_botstat.c"
	"${DIR_SRC}/bot_botthink.c"
	"${DIR_SRC}/bot_botwater.c"
	"${DIR_SRC}/bot_botweap.c"
	"${DIR_SRC}/bot_client.c"
	"${DIR_SRC}/bot_commands.c"
	"${DIR_SRC}/bot_items.c"
	"${DIR_SRC}/bot_load.c"
	"${DIR_SRC}/bot_loadmap.c"
	"${DIR_SRC}/bot_match.c"
	"${DIR_SRC}/bot_movement.c"
	"${DIR_SRC}/bot_routing.c"
	"${DIR_SRC}/bot_world.c"
	"${DIR_SRC}/buttons.c"
	"${DIR_SRC}/captain.c"
	"${DIR_SRC}/challenge.c"
	"${DIR_SRC}/coach.c"
	"${DIR_SRC}/clan_arena.c"
	"${DIR_SRC}/client.c"
	"${DIR_SRC}/combat.c"
	"${DIR_SRC}/commands.c"
	"${DIR_SRC}/ctf.c"
	"${DIR_SRC}/doors.c"
	"${DIR_SRC}/fb_globals.c"
	"${DIR_SRC}/files.c"
	"${DIR_SRC}/func_bob.c"
	"${DIR_SRC}/func_laser.c"
	"${DIR_SRC}/g_cmd.c"
	"${DIR_SRC}/globals.c"
	"${DIR_SRC}/g_mem.c"
	"${DIR_SRC}/grapple.c"
	"${DIR_SRC}/g_spawn.c"
	"${DIR_SRC}/g_userinfo.c"
	"${DIR_SRC}/g_utils.c"
	"${DIR_SRC}/g_syscalls_extra.c"
	"${DIR_SRC}/hiprot.c"
	"${DIR_SRC}/hoonymode.c"
	"${DIR_SRC}/items.c"
	"${DIR_SRC}/logs.c"
	"${DIR_SRC}/maps.c"
	"${DIR_SRC}/maps_map_amphi2.c"
	"${DIR_SRC}/maps_map_dm3.c"
	"${DIR_SRC}/maps_map_dm4.c"
	"${DIR_SRC}/maps_map_dm6.c"
	"${DIR_SRC}/maps_map_povdmm4.c"
	"${DIR_SRC}/marker_load.c"
	"${DIR_SRC}/marker_util.c"
	"${DIR_SRC}/match.c"
	"${DIR_SRC}/mathlib.c"
	"${DIR_SRC}/misc.c"
	"${DIR_SRC}/motd.c"
	"${DIR_SRC}/plats.c"
	"${DIR_SRC}/player.c"
	"${DIR_SRC}/q_shared.c"
	"${DIR_SRC}/race.c"
	"${DIR_SRC}/rng.c"
	"${DIR_SRC}/rng_gen_impl.c"
	"${DIR_SRC}/rng_seed_impl.c"
	"${DIR_SRC}/route_calc.c"
	"${DIR_SRC}/route_fields.c"
	"${DIR_SRC}/route_lookup.c"
	"${DIR_SRC}/runes.c"
	"${DIR_SRC}/server.c"
	"${DIR_SRC}/sp_ai.c"
	"${DIR_SRC}/sp_boss.c"
	"${DIR_SRC}/sp_client.c"
	"${DIR_SRC}/sp_demon.c"
	"${DIR_SRC}/sp_dog.c"
	"${DIR_SRC}/spectate.c"
	"${DIR_SRC}/sp_enforcer.c"
	"${DIR_SRC}/sp_fish.c"
	"${DIR_SRC}/sp_hknight.c"
	"${DIR_SRC}/sp_knight.c"
	"${DIR_SRC}/sp_monsters.c"
	"${DIR_SRC}/sp_ogre.c"
	"${DIR_SRC}/sp_oldone.c"
	"${DIR_SRC}/sp_shalrath.c"
	"${DIR_SRC}/sp_shambler.c"
	"${DIR_SRC}/sp_soldier.c"
	"${DIR_SRC}/sp_tarbaby.c"
	"${DIR_SRC}/sp_wizard.c"
	"${DIR_SRC}/sp_zombie.c"
	"${DIR_SRC}/stats.c"
	"${DIR_SRC}/statsTables.c"
	"${DIR_SRC}/stats_json.c"
	"${DIR_SRC}/stats_xml.c"
	"${DIR_SRC}/subs.c"
	"${DIR_SRC}/teamplay.c"
	"${DIR_SRC}/triggers.c"
	"${DIR_SRC}/vip.c"
	"${DIR_SRC}/vote.c"
	"${DIR_SRC}/weapons.c"
	"${DIR_SRC}/world.c"
	)

# Build native library.
add_library(${PROJECT_NAME} SHARED ${SRC_COMMON} ${SRC_NATIVE})
target_include_directories(${PROJECT_NAME} PRIVATE "include")
set_target_properties(${PROJECT_NAME}
	PROPERTIES PREFIX "" # Strip lib prefix.
	C_VISIBILITY_PRESET hidden # Hide all symbols unless excplicitly marked to export.
	)
target_compile_definitions(${PROJECT_NAME} PRIVATE GIT_COMMIT="${GIT_COMMIT}")
if(BOT_SUPPORT)
	target_compile_definitions(${PROJECT_NAME} PRIVATE BOT_SUPPORT=1)
endif()

if(CSQC_SUPPORT)
	target_compile_definitions(${PROJECT_NAME} PRIVATE CSQC_SUPPORT=1)
endif()

# Build the client-side QuakeC (qcsrc) that the server hands to CSQC-capable
# clients, with fteqcc, which is found or built (cmake/fteqcc.cmake). It is
# compiled in the build directory, into csprogs.dat beside the mod, with
# csprogs.lno, its table of line numbers for error messages and debuggers.
if(CSQC_SUPPORT AND BUILD_CSPROGS)
	include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/fteqcc.cmake")
	file(GLOB CSPROGS_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/qcsrc/*.qc"
		"${CMAKE_CURRENT_SOURCE_DIR}/qcsrc/progs.src")
	add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/csprogs.dat" "${CMAKE_CURRENT_BINARY_DIR}/csprogs.lno"
		COMMAND "${CMAKE_COMMAND}" "-DFTEQCC=${KTX_FTEQCC_EXE}" "-DSRC=${CMAKE_CURRENT_SOURCE_DIR}/qcsrc"
			"-DOUT=${CMAKE_CURRENT_BINARY_DIR}" "-DKTX_WARNINGS_AS_ERRORS=${KTX_WARNINGS_AS_ERRORS}"
			-P "${CMAKE_CURRENT_SOURCE_DIR}/cmake/csprogs.cmake"
		DEPENDS ${CSPROGS_SOURCES} "${KTX_FTEQCC_EXE}" "${CMAKE_CURRENT_SOURCE_DIR}/cmake/csprogs.cmake"
		COMMENT "Compiling csprogs.dat"
		VERBATIM
		)
	add_custom_target(csprogs ALL
		DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/csprogs.dat" "${CMAKE_CURRENT_BINARY_DIR}/csprogs.lno")
endif()
if(FTESV)
	target_compile_definitions(${PROJECT_NAME} PRIVATE FTESV=1)
endif()
# If not Miscrosoft compilator - then set additional options for linker.
if (CMAKE_C_COMPILER_ID STREQUAL "MSVC")
	# 4100 - unused parameter
	# 4210 - using extern keyword in functions
	# 4456 - shadowing locals, broadly used
	# 4459 - shadowing globals, broadly used
	target_compile_options(${PROJECT_NAME} PRIVATE /W4 /std:c17 /wd4100 /wd4210 /wd4456 /wd4459)
else()
	target_compile_options(${PROJECT_NAME} PRIVATE -Wall -std=gnu17)

	check_c_compiler_flag("-Wstrict-prototypes" HAS_CFLAG_STRICT_PROTOTYPES)
	if (HAS_CFLAG_STRICT_PROTOTYPES)
		target_compile_options(${PROJECT_NAME} PRIVATE -Werror=strict-prototypes)
	endif()

	check_c_compiler_flag("-Wstrlcpy-strlcat-size" HAS_STRLCPY_STRLCAT_SIZE)
	if (HAS_STRLCPY_STRLCAT_SIZE)
		target_compile_options(${PROJECT_NAME} PRIVATE -Werror=strlcpy-strlcat-size)
	endif()

	if(SANITIZE)
		target_compile_options(${PROJECT_NAME} PRIVATE -fsanitize=address,undefined -fno-omit-frame-pointer)
		# clang links the shared sanitizer runtime into a shared library only when asked
		if(CMAKE_C_COMPILER_ID MATCHES "Clang" AND NOT APPLE)
			target_link_options(${PROJECT_NAME} PRIVATE -shared-libsan)
		endif()
		target_link_options(${PROJECT_NAME} PRIVATE -fsanitize=address,undefined)
	endif()

	# Apple's linker already rejects undefined symbols by default.
	if(NOT APPLE)
		target_link_options(${PROJECT_NAME} PRIVATE "-Wl,--no-undefined")
	endif()
	target_link_libraries(${PROJECT_NAME} PRIVATE m) # Link with libm.
endif()


# Build QVM tools if needed.
find_program(Q3ASM q3asm)
if(Q3ASM)
	message(STATUS "q3asm found at ${Q3ASM}")
	set(QVM_LINKER "${Q3ASM}")
else()
	message(STATUS "q3asm not found, compiling bundled q3asm.")
	# EXCLUDE_FROM_ALL tells to not build tools if they does not required, for example if you build native library only.
	add_subdirectory(tools/q3asm EXCLUDE_FROM_ALL)
	set(QVM_LINKER "$<TARGET_FILE:q3asm>")
endif()

# q3lcc ignores -Werror. Pass the whole command as one -D argument so
# older CMake versions don't interpret q3lcc's -S as a source directory.
function(qvm_command out)
	if(KTX_WARNINGS_AS_ERRORS)
		string(REPLACE ";" "\\;" args "${ARGN}")
		set(${out} "${CMAKE_COMMAND}" "-DQVM_COMMAND=${args}" -P
			"${CMAKE_CURRENT_SOURCE_DIR}/cmake/check-qvm.cmake" PARENT_SCOPE)
	else()
		set(${out} "${ARGN}" PARENT_SCOPE)
	endif()
endfunction()

# Set up vars for QVM library.
set(VM_DIR "vm")
add_custom_target(vmdir
	COMMAND ${CMAKE_COMMAND} -E make_directory ${VM_DIR}
	)
set(QVM_COMPILER "q3lcc")
set(QVM_C_FLAGS -DQ3_VM -S -Wf-target=bytecode -Wf-g -DGIT_COMMIT=\"${GIT_COMMIT}\")
if(BOT_SUPPORT)
	set(QVM_C_FLAGS ${QVM_C_FLAGS} -DBOT_SUPPORT=1)
endif()
if(CSQC_SUPPORT)
	set(QVM_C_FLAGS ${QVM_C_FLAGS} -DCSQC_SUPPORT=1)
endif()
set(QVM_INCDIR "${CMAKE_CURRENT_SOURCE_DIR}/include")

# Write first chunk of QVM_LIST_FILE.
set(QVM_LIST_FILE "${CMAKE_CURRENT_BINARY_DIR}/game.q3asm")
file(WRITE ${QVM_LIST_FILE} "-o ${PROJECT_NAME}\n")

# Cycle through sources and fill in SRC_ASM varible, continue generate QVM_LIST_FILE.
foreach(file ${SRC_COMMON} ${SRC_VM})
	get_filename_component(file_asm ${file} NAME_WE) # Get basename without extension.
	string(CONCAT file_asm ${file_asm} ".asm") # Add asm extension.
	list(APPEND SRC_ASM ${file_asm}) # Fill in SRC_ASM list. 
	file(APPEND ${QVM_LIST_FILE} "${VM_DIR}/${file_asm}\n") # Continue generate QVM_LIST_FILE.
	get_filename_component(src_dir ${file} DIRECTORY)
	file(RELATIVE_PATH QVM_RELINCDIR "${CMAKE_CURRENT_SOURCE_DIR}/${src_dir}" "${QVM_INCDIR}")
	# Add command to compile c to asm.
	qvm_command(compile ${QVM_COMPILER} ${QVM_C_FLAGS} -I${QVM_RELINCDIR}
		"${CMAKE_CURRENT_SOURCE_DIR}/${file}" -o "${VM_DIR}/${file_asm}")
	add_custom_target(${file_asm}
		COMMAND ${compile}
		DEPENDS vmdir
		SOURCES ${file}
		VERBATIM
	)
endforeach()

# Copy file, but also add dependency.
configure_file(${CMAKE_CURRENT_SOURCE_DIR}/${DIR_SRC}/${SRC_VM_SYSCALL} ${VM_DIR}/${SRC_VM_SYSCALL})
# Append last chunk of data in QVM_LIST_FILE.
file(APPEND ${QVM_LIST_FILE} "${VM_DIR}/${SRC_VM_SYSCALL}\n")
# Print location of the file.
message(STATUS ${QVM_LIST_FILE})
# Add custom target for processing asm files and generating QVM library.
qvm_command(assemble "${QVM_LINKER}" -m -f "${QVM_LIST_FILE}")
add_custom_target(qvm
	COMMAND ${assemble}
	DEPENDS ${SRC_ASM}
	VERBATIM
)
