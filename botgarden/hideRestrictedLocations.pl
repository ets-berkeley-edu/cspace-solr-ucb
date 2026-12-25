# Hides the locations of accessions marked "Restricted", for the public core.
#
# usage: perl hideRestrictedLocations.pl header4Solr.csv public.metadata.csv > d8.csv
#
# Columns are found by name in the header file, so adding or moving a column can't break this. It stops with an
# error, and solrETL-public.sh then leaves the public core as it was, if a column is missing or a row doesn't have
# the header's columns. The header's last column, blob_ss, isn't in the rows yet: mergeObjectsAndMedia.pl adds it.
use strict;
use warnings;

my $flag = 'accessrestrictions_s';
# what replaces a value that isn't empty; empty values stay empty
my %replacement = (
  gardenlocation_s => 'Location Restricted',
  fcpverbatim_s    => 'Undisclosed',
  latlong_p        => '',
  latitude_f       => '',
  longitude_f      => '',
  trscoordinates_s => '',
);

die "usage: $0 header metadata\n" unless @ARGV == 2;
my ($headerfile, $metadatafile) = @ARGV;

open(my $header, '<', $headerfile) or die "couldn't open header file $headerfile: $!\n";
my $names = <$header>;
die "header file $headerfile is empty\n" unless defined $names;
$names =~ s/[\r\n]+$//;
my @names = split /\t/, $names, -1;
die "the header's last column is $names[-1], not blob_ss\n" unless $names[-1] eq 'blob_ss';
pop @names;

my %column;
foreach my $i (0 .. $#names) {
  die "the header has two columns named $names[$i]\n" if exists $column{$names[$i]};
  $column{$names[$i]} = $i;
}
foreach my $name ($flag, sort keys %replacement) {
  die "the header has no column named $name\n" unless exists $column{$name};
}

my ($rows, $restricted) = (0, 0);
open(my $metadata, '<', $metadatafile) or die "couldn't open metadata file $metadatafile: $!\n";
while (my $row = <$metadata>) {
  $rows++;
  my $ending = $row =~ s/([\r\n]+)$// ? $1 : '';
  my @cells = split /\t/, $row, -1;
  # the row's number only: its values may be the ones to hide
  die "row $rows has " . @cells . " columns, not " . @names . "\n" unless @cells == @names;
  if ($cells[$column{$flag}] =~ /Restricted/) {
    $restricted++;
    foreach my $name (keys %replacement) {
      $cells[$column{$name}] = $replacement{$name} if $cells[$column{$name}] ne '';
    }
  }
  print join("\t", @cells) . $ending;
}
close(STDOUT) or die "couldn't write the output: $!\n";
warn "rows: $rows\nrestricted: $restricted\n";
