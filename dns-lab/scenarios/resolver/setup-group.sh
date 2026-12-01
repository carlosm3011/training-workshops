# resolver's starting state is signing's end: the zone signed on a primary
# and two secondaries, its DS in lab., the chain validated. Built by running
# tsig's and signing's own solve.sh, in order, so they can't drift apart.
. "$dir/tsig/solve.sh"
. "$dir/signing/solve.sh"
