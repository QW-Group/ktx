# cmake -DFTEQCC=<fteqcc> -DSRC=<qcsrc> -DOUT=<dir> -P csprogs.cmake
#
# Compiles the client-side QuakeC in SRC into OUT/csprogs.dat, and writes
# OUT/csprogs.lno beside it: the table of line numbers with which an engine
# names the source line in an error or a debugger. Optimising drops that table
# unless -Flno asks for it.
#
# fteqcc writes where progs.src says, beside it, so it compiles a copy in
# OUT/qcsrc and the source tree is left alone. It also exits with success when
# it could not write its output, so the files are checked for. Quiet unless it
# fails.

file(REMOVE_RECURSE "${OUT}/qcsrc")
file(MAKE_DIRECTORY "${OUT}/qcsrc")
file(GLOB sources "${SRC}/*.qc" "${SRC}/progs.src")
file(COPY ${sources} DESTINATION "${OUT}/qcsrc")

# -O2 strips filenames, but -Flno needs them for the line number table.
set(flags -O2 -Ono-filenames -Flno -Wall)
if(KTX_WARNINGS_AS_ERRORS)
	# Without -v, fteqcc can collapse unused extension warnings into a note.
	list(APPEND flags -Werror -v)
endif()
execute_process(COMMAND "${FTEQCC}" -srcfile progs.src ${flags}
	WORKING_DIRECTORY "${OUT}/qcsrc"
	RESULT_VARIABLE result
	OUTPUT_VARIABLE output
	ERROR_VARIABLE output)
if(NOT result EQUAL 0 OR NOT EXISTS "${OUT}/qcsrc/csprogs.dat" OR NOT EXISTS "${OUT}/qcsrc/csprogs.lno")
	message(FATAL_ERROR "fteqcc couldn't compile ${SRC} (${result}):\n${output}")
endif()

# A #pragma warning enable directive can override -Werror (e.g. F302 in
# fteextensions.qc). MSVC-style output omits the final warning count.
if(KTX_WARNINGS_AS_ERRORS)
	# Match file:line:, file(line) : or :: at the start of a diagnostic.
	# A #message can quote a warning or the summary anywhere in its text.
	set(location "([A-Za-z]:)?[^:\r\n]+(:[0-9]+:|[(][0-9]+[)] :)")
	if(output MATCHES "(^|[\r\n])(${location}|::) warning( [A-Za-z0-9_-]+)?:"
			OR output MATCHES "(^|[\r\n])Done[.] [1-9][0-9]* warnings?([\r\n]|$)")
		message(FATAL_ERROR "Treating CSQC warnings as errors:\n${output}")
	endif()
endif()

execute_process(COMMAND "${CMAKE_COMMAND}" -E copy "${OUT}/qcsrc/csprogs.dat" "${OUT}/qcsrc/csprogs.lno" "${OUT}")
