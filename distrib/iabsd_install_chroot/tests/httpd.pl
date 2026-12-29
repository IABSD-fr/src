#!/usr/bin/perl

use strict;
use warnings;
use IO::Socket::INET;

@ARGV == 3 or die "usage: $0 sets-directory port-file request-log\n";
my ($root, $portfile, $requests) = @ARGV;
my $server = IO::Socket::INET->new(
    LocalAddr => '127.0.0.1',
    LocalPort => 0,
    Listen => 5,
    ReuseAddr => 1,
) or die "listen: $!\n";

$SIG{PIPE} = 'IGNORE';
$SIG{TERM} = sub { exit 0 };
open my $port, '>', $portfile or die "$portfile: $!\n";
print {$port} $server->sockport, "\n";
close $port or die "$portfile: $!\n";

while (my $client = $server->accept) {
    $client->autoflush(1);
    my $request = <$client>;
    next unless defined $request;
    my ($route, $name) = $request =~
        m{\AGET /(sets|truncated|missing)/([A-Za-z0-9][A-Za-z0-9_.-]*) HTTP/1\.[01]\r?\n\z};
    while (my $header = <$client>) {
        last if $header =~ /^\r?\n$/;
    }
    my $status = '404 Not Found';
    my $body = "Not found\n";
    my $length = length $body;
    if (defined $name) {
        open my $log, '>>', $requests or die "$requests: $!\n";
        print {$log} "$name\n";
        close $log or die "$requests: $!\n";
        if ($route ne 'missing' && -f "$root/$name") {
            open my $file, '<', "$root/$name" or die "$root/$name: $!\n";
            binmode $file;
            local $/;
            $body = <$file>;
            close $file;
            $length = length $body;
            $status = '200 OK';
            if ($route eq 'truncated' && $name =~ /\.tgz$/) {
                $body = substr $body, 0, int($length / 2);
            }
        }
    }
    print {$client} "HTTP/1.0 $status\r\n",
        "Content-Length: $length\r\n",
        "Content-Type: application/octet-stream\r\n",
        "Connection: close\r\n\r\n", $body;
    close $client;
}
