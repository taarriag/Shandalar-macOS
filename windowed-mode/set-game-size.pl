#!/usr/bin/perl
# Sets the Windows 98 screen size the game runs at (the game has its own artwork for
# all three sizes). It changes four numbers inside two of the wrapper's own helper
# programs in the disk image: SETMODE.EXE sets the size, BOOTUI.EXE checks it.
# Nothing is moved or grown, and nothing is written unless all four are found and at
# least one has to change.
# Usage: set-game-size.pl IMAGE 1024x768|800x600|640x480
use strict;
use warnings;
my ($image, $size) = @ARGV;
my %known = map { $_ => 1 } qw(1024x768 800x600 640x480);
die "unknown game size\n" unless $size && $known{$size};
my ($w, $h) = split /x/, $size;

# Machine code just before each number, and the distance between the two.
my %code = (
  setmode => ["\xc7\x05\x6c\x40\x40\x00", "\xc7\x05\x70\x40\x40\x00", 10],
  bootui  => ["\x81\x3d\x74\x50\x40\x00", "\x81\x3d\x78\x50\x40\x00", 12],
);
# Where that code is in the image made by the wrapper v1.1.5; searched if not there.
my %usual = (setmode => 525021184 + 1035, bootui => 525119488 + 1245);

open my $f, '+<:raw', $image or die "cannot open the disk image: $!\n";
sub Matches {
  my ($name, $at) = @_;
  my ($a, $b, $gap) = @{$code{$name}};
  seek $f, $at, 0;
  return 0 unless read($f, my $d, $gap + 10) == $gap + 10;
  return 0 unless substr($d, 0, 6) eq $a && substr($d, $gap, 6) eq $b;
  return $known{unpack('V', substr $d, 6, 4) . 'x' . unpack('V', substr $d, $gap + 6, 4)};
}
sub Locate {
  my ($name) = @_;
  return $usual{$name} if Matches($name, $usual{$name});
  my ($chunk, $at) = (1 << 24, 0);
  while (seek($f, $at, 0) && read $f, my $d, $chunk + 64) {
    my $i = -1;
    while (($i = index $d, $code{$name}[0], $i + 1) >= 0) {
      return $at + $i if Matches($name, $at + $i);
    }
    $at += $chunk;
  }
  die "$name not found in the disk image; game size not changed\n";
}
my %at = map { $_ => Locate($_) } keys %code;
for my $name (keys %code) {
  for ([6, $w], [$code{$name}[2] + 6, $h]) {
    my ($offset, $number) = ($at{$name} + $_->[0], pack 'V', $_->[1]);
    seek $f, $offset, 0;
    read $f, my $old, 4;
    next if $old eq $number;
    seek $f, $offset, 0;
    print $f $number;
  }
}
close $f or die "could not write the disk image: $!\n";
