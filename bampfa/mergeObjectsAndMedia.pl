use strict;

my %count ;
my $delim = "\t";
# 'public' adds a second column, blobmedia_ss, for Serena (CSW-1067). solrETL-internal.sh leaves it out:
# the column must match the header each script makes.
my $runtype = $ARGV[2] || '';

open MEDIA,$ARGV[0] || die "couldn't open media file $ARGV[0]";
my %media ;
# the Media CSID for each Blob CSID, for blobmedia_ss: the first Media record seen for the Blob,
# so a Blob gets the same Media CSID in every document
my %media_of_blob ;
while (<MEDIA>) {
  $count{'media'}++;
  chomp;
  s/\r//g;
  my ($objectcsid, $objectnumber, $mediacsid, $description, $filename, $creatorrefname, $creator, $blobcsid, $copyrightstatement, $identificationnumber, $rightsholderrefname, $rightsholder, $contributor, $approvedforweb, $imageType) = split /$delim/;
  #print "$blobcsid $objectcsid\n";
  $media{$objectcsid} .= $blobcsid . '|';
  $media_of_blob{$blobcsid} = $mediacsid unless $media_of_blob{$blobcsid};
}

open METADATA,$ARGV[1] || die "couldn't open metadata file $ARGV[1]";
while (<METADATA>) {
  $count{'metadata'}++;
  chomp;
  s/\r//g;
  # for bampfa, the first field is the csid
  my ($objectid, @rest) = split /$delim/;
  # insert list of blobs as final column
  my $mediablobs = $media{$objectid};
  if ($mediablobs) {
    $count{'matched'}++;
  }
  else {
    $count{'unmatched'}++;
  }
  $mediablobs =~ s/\|$//; # get rid of trailing delimiter
  my $line = $_ . $delim . $mediablobs;
  if ($runtype eq 'public') {
    # '<blob CSID>:<media CSID>' for each Blob in blob_ss, once each
    my %seen;
    my @pairs = map { $_ . ':' . $media_of_blob{$_} } grep { $_ ne '' && !$seen{$_}++ } split /\|/, $mediablobs;
    $line .= $delim . join('|', @pairs);
  }
  print $line . "\n";
}

foreach my $s (sort keys %count) {
 warn $s . ": " . $count{$s} . "\n";
}
