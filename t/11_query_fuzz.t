use strict;
use warnings;
use utf8;
use Test::More;
use URI::Escape qw(uri_escape_utf8);
use Zengin::PL::API;

my $api = Zengin::PL::API->new;
my @chars = split //, "銀行ｶﾞぱ🏦 +%&;=?#01\0\n";
srand 2026;
for my $case (1 .. 256) {
    my $value = join '', map { $chars[int rand @chars] } 1 .. int rand 64;
    my $encoded = uri_escape_utf8($value);
    $encoded =~ s/%20/+/g if $case % 2;
    my $query = "q=old&%71=$encoded&empty&code=001";
    is_deeply($api->_parse_query_string($query),
        { q => $value, empty => '', code => '001' },
        "query round trip case $case") or diag $query;
}
done_testing;
