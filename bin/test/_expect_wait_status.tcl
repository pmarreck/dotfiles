# Shared by the tests that drive a program through expect.
#
# expect's wait reports a child killed by a signal as status 0, followed by CHILDKILLED and
# the signal's name, so a test that exits with that status reads a crash or a kill as
# success. wait_status gives the status a shell would report instead: the exit status, or
# 128 plus the signal's number. A failed wait or an unknown kind of result raises an error,
# which makes expect exit nonzero rather than guess.
#
# Load it from the path the test exports, and pass it the result of wait:
#   source $env(EXPECT_WAIT_STATUS)
#   exit [wait_status [wait]]
# expect-wait-status_test checks that every wait in the tests goes through it.

proc wait_status {result} {
	if {[lindex $result 2] != 0} {
		error "expect's wait failed with errno [lindex $result 3]: $result"
	}
	switch -- [lindex $result 4] {
		"" {
			return [lindex $result 3]
		}
		CHILDKILLED {
			# Signal numbers differ between platforms; Bash's kill gives this one's.
			set number [exec bash -c {builtin kill -l "$1"} wait-status [lindex $result 5]]
			return [expr {128 + $number}]
		}
		default {
			error "expect's wait returned an unknown kind of result: $result"
		}
	}
}
