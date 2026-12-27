# q3cpp prefixes diagnostics with "cpp:", q3rcc uses "warning:" and
# q3asm prints "Warning:" on stdout. All three can return success.
execute_process(COMMAND ${QVM_COMMAND}
	RESULT_VARIABLE result
	OUTPUT_VARIABLE output
	ERROR_VARIABLE output)
if(NOT result STREQUAL "0")
	message(FATAL_ERROR "QVM command failed (${result}):\n${output}")
elseif(output MATCHES "(^|[\r\n])cpp:|(^|[ \t\r\n])[Ww]arning:")
	message(FATAL_ERROR "Treating QVM warning as an error:\n${output}")
elseif(NOT output STREQUAL "")
	message("${output}")
endif()
