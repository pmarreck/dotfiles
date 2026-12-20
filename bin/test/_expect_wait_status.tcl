# Shared by the tests that drive a program through expect.
#
# expect's wait reports a child killed by a signal as status 0, followed by CHILDKILLED and
# the signal's name, so a test that exits with that status reads a crash or a kill as
# success. These procedures read wait's result instead. A failed wait or an unknown kind of
# result raises an error, which makes expect exit nonzero rather than guess.
#
# wait_outcome tells a normal exit from a signal: it returns "exit N" or "signal NAME".
# Use it when a test must tell a program that was killed by Ctrl-C from one that caught
# SIGINT and exited 130, because a calling shell acts differently on each.
#
# wait_status gives the status a shell would report: the exit status, or 128 plus the
# signal's number. A shell cannot tell an exit status above 128 from a signal, so
# wait_status refuses one with an error. A status above 128 from wait_status therefore
# always means the child was killed by that signal.
#
# Load it from the path the test exports, and pass it the result of wait:
#   source $env(EXPECT_WAIT_STATUS)
#   exit [wait_status [wait]]
#   puts [wait_outcome [wait]]
# expect-wait-status_test checks that every wait in the tests goes through one of them.

proc wait_outcome {result} {
	if {[lindex $result 2] != 0} {
		error "expect's wait failed with errno [lindex $result 3]: $result"
	}
	switch -- [lindex $result 4] {
		"" {
			return [list exit [lindex $result 3]]
		}
		CHILDKILLED {
			return [list signal [lindex $result 5]]
		}
		default {
			error "expect's wait returned an unknown kind of result: $result"
		}
	}
}

proc wait_status {result} {
	lassign [wait_outcome $result] kind value
	if {$kind eq "signal"} {
		# Signal numbers differ between platforms; Bash's kill gives this one's.
		set number [exec bash -c {builtin kill -l "$1"} wait-status $value]
		return [expr {128 + $number}]
	}
	if {$value > 128} {
		error "expect's wait reports exit status $value, which a shell cannot tell from a signal; use wait_outcome: $result"
	}
	return $value
}
