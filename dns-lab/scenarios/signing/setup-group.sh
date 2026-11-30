# signing's starting state is tsig's end: the zone on a primary and two
# secondaries with a TSIG key they share. Built by running tsig's own
# solve.sh, so the two scenarios can't drift apart.
. "$dir/tsig/solve.sh"
