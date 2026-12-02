# resolver-hardening's starting state is resolver's end: signing's end plus
# the group's resolver on -3, which -0 uses. Built by running resolver's
# own setup-group.sh and solve.sh, in order, so they can't drift apart.
. "$dir/resolver/setup-group.sh"
. "$dir/resolver/solve.sh"
