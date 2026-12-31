package Biotool::SeqIO;

use 5.26.0;
use strict;
use Data::Dumper;
use File::Basename;
use lib '..';
use Biotool::Logger;

sub uri_escape {
  my($s) = @_;
  return '' unless defined $s;
  $s =~ s/([\t\n\r%;=&,])/sprintf("%%%02X", ord($1))/ge;
  return $s;
}
sub uri_unescape {
  my($s) = @_;
  return '' unless defined $s;
  $s =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
  return $s;
}

#...................................................

sub load_sequence {
  my($fname, $opt) = @_;
  # FIXME: could use IO::Handle->ungetc() here?
  $_ = $fname;
  return read_gff3($fname, $opt) if m/\.gff/i;
  return read_genbank($fname, $opt) if m/\.(gbk|gb|gbff)/i;
  err("FASTQ reading is not implemented yet") if m"\.f(ast)?q"i;
  return read_fasta($fname, $opt);
}

#...................................................
sub write_fasta {
  my($fname, $seqs, $opt) = @_;
  my $width = ($opt && $$opt{width}) ? $$opt{width} : 60;
  open my $FASTA, '>', $fname or err("Could not write FASTA '$fname': $!");
  for my $seq (@$seqs) {
    print $FASTA ">", $$seq{ID};
    print $FASTA " ", $$seq{DESC} if defined $$seq{DESC} && length $$seq{DESC};
    print $FASTA "\n";
    my $s = $$seq{SEQ} // '';
    if ($width > 0 && length($s) > 0) {
      for (my $i = 0; $i < length($s); $i += $width) {
        print $FASTA substr($s, $i, $width), "\n";
      }
    }
    else {
      print $FASTA $s, "\n";
    }
  }
  close $FASTA;
  return;
}

#...................................................
sub read_fasta {
  my($fname, $opt) = @_;
  open my $FASTA, '<', $fname or err("Could not read FASTA '$fname': $!");
  my @seq;
  my($id,$desc,$seq);
  while (<$FASTA>) {
    #msg("line=[$_]");
    chomp;
    if (m/^\s*>(\S+)(?:\s+(.*))?$/) {
      push @seq, { ID=>$id,DESC=>$desc,SEQ=>$seq } if defined $id;
      ($id,$desc) = ($1,$2);
      #msg("id=[$id] desc=[$desc]");
      $seq = '';
    }
    else {
      $seq .= $_ if defined $id;
    }
  }
  push @seq, { ID=>$id,DESC=>$desc,SEQ=>$seq } if defined $id;
  close $FASTA;
  
  map { $_->{SEQ} =~ s/[^AGTC]/N/gi } @seq if $$opt{ambig};
  map { $_->{SEQ} = uc $_->{SEQ} } @seq if $$opt{upper};
  map { $_->{SEQ} = lc $_->{SEQ} } @seq if $$opt{lower};
  
  return \@seq;
}

#...................................................

my %GFFCOL = (
  0 => 'seqid',
  1 => 'source',
  2 => 'ftype',
  3 => 'begin',
  4 => 'end',
  5 => 'score',
  6 => 'strand',
  7 => 'phase',
);

sub read_gff3 {
  my($fname, $opt) = @_;
  open my $GFF, '<', $fname or err("Could not read GFF3 '$fname': $!");
  my %seq;
  my $id;  # id of curr seq when in fasta section
  while (<$GFF>) {
    chomp;
    # header or comment line?
    next if m/^#/;
    # start of a fasta seq
    if (m/^>(\S+)/) {
      $id = $1;
      $seq{$id}{ID} = $id;
      #msg("fst now $id");
    }
    # in a fasta seq
    elsif ($id) {
      $seq{$id}{SEQ} .= $_;
      #msg("$id .= $_");
    }
    # in a GFF line
    else {
      my @col = split m/\t/;
      err("Bad GFF line: $_") unless @col==9;
      #msg("GFF=[@col]");
      my %anno;
      # the standard columns 1..8
      $seq{$col[0]}{ID} = $col[0];
      for my $c (keys %GFFCOL) {
        #msg("col $c = $col[$c] => ", $GFFCOL{$c});
        $anno{ $GFFCOL{$c} } = uri_unescape($col[$c]);
      }
      # column 9 key value pairs
      # FIXME: handle URI encoding! URI::Escape
      for my $kv (split m';', $col[8]) {
        my($k, $v) = split m/=/, $kv, 2;
        $anno{$k} = uri_unescape($v);
      }
      #print STDERR Dumper(\%anno);
      push @{ $seq{$col[0]}{ANNO} }, \%anno;
    }
  }
  close $GFF;
  #print Dumper(\%seq);
  return [ values %seq ];
}

#...................................................
sub write_gff3 {
  my($fname, $seqs, $opt) = @_;
  open my $GFF, '>', $fname or err("Could not write GFF3 '$fname': $!");
  
  # header
  print $GFF "##gff-version 3\n";
  for my $s (@$seqs) {
    printf $GFF "##sequence-region %s 1 %d\n",
      $s->{ID}, length($$s{SEQ});
  }
  
  # annotations
  for my $s (@$seqs) {
    if (exists $s->{ANNO}) {
      for my $f (@{ $s->{ANNO} }) {
        print $GFF join("\t", 
          map { (defined $f->{$_} && length $f->{$_}) ? uri_escape($f->{$_}) : '.' } (map { $GFFCOL{$_} } 0..7) 
        );
        my %SKIP = map { $_=>1 } values %GFFCOL;
        my @attr = map { uri_escape($_)."=".uri_escape($f->{$_}) }
          (grep { ! $SKIP{$_} && defined $f->{$_} } sort keys %$f);
        print $GFF "\t", (@attr ? join(";", @attr) : '.');
        print $GFF "\n";
      }
    }
  }
  
  # sequences (optionally)
  unless ($$opt{noseq}) {
    print $GFF "##FASTA\n";
    for my $s (@$seqs) {
      print $GFF ">", $$s{ID},"\n", $$s{SEQ},"\n";
    }
  }
  close $GFF;
  return;
}

#...................................................
sub read_genbank {
  my($fname, $opt) = @_;
  my @seq;
  open my $GBK, '<', $fname or err("Could not read GenBank '$fname': $!");
  my %s;
  my %f;
  my $last_tag = '';
  while (<$GBK>) {
    chomp;
    # start a new record
    if (m/^LOCUS\s+(\S+)/) {
      %s = (ID => $1); # start new seq
      %f = ();
      $last_tag = '';
    }
    # description
    elsif (m/^DEFINITION\s+(.*)$/) {
      $s{DESC} = $1;
    }
    # chunk of DNA
    elsif (m/^\s*\d+ ([a-z ]+)$/) {
      my $dna = $1;
      $dna =~ s/\s//g;
      $s{SEQ} .= $dna;
    }
    # CDS complement(400..600) or join(100..200,300..400)
    elsif (m/^\s{5}(\S+)\s+(\S+)/) {
      my($ftype, $loc) = ($1, $2);
      my @coords = $loc =~ m/(\d+)/g;
      if (@coords >= 2) {
        # save prev one if there was one
        push @{$s{ANNO}}, { %f } if $f{ftype};
        # start new one
        %f = (
          seqid => $s{ID}, 
          ftype => $ftype,
          begin => $coords[0], 
          end => $coords[-1],
          strand => ($loc =~ m/^complement/i) ? '-' : '+',
        );
        $last_tag = '';
      }
    }
    # /tag=value
    elsif (m'^\s{21}/(\w+)=(.*)$') {
      $last_tag = $1;
      my $val = $2;
      my $quoted = ($val =~ s/^"//);
      my $closed = !$quoted || ($val =~ s/"$//);
      $f{$last_tag} = $val;
      $last_tag = '' if $closed;
    }
    # continuation of multi-line /tag="value..."
    elsif ($last_tag && m'^\s{21}(.+)$') {
      my $cont = $1;
      my $closed = ($cont =~ s/"$//);
      my $sep = ($last_tag eq 'translation') ? '' : ' ';
      $f{$last_tag} .= $sep . $cont;
      $last_tag = '' if $closed;
    }
    # end of record
    elsif (m{^//}) {
      push @{$s{ANNO}}, { %f } if $f{ftype};
      %f = ();
      $last_tag = '';
      push @seq, { %s };
    }
  }
  close $GBK;
  return \@seq;
}

#..................................................
my %GBK_SKIP = (map { $_=>1 }
  qw(ID Parent Name ftype begin 
     end strand phase score seqid source)
);

my %GFF2GBK = (
  'ID' => 'locus_tag',
  'Name' => 'gene',
  'Dbxref' => 'db_xref',
);

sub write_genbank {
  my($fname, $seqs, $opt) = @_;
  open my $GBK, '>', $fname or err("Could not write GenBank '$fname': $!");
  for my $s (@$seqs) {
    my $L = length $$s{SEQ};

    # header
    printf $GBK "%-10s  %-16s%12d bp    DNA    linear    UNK 01-JAN-1970\n",
      'LOCUS', $$s{ID}, $L;
    printf $GBK "%-10s  %s\n", 
      'DEFINITION', $$s{DESC}||'';
    printf $GBK "%-10s  %s\n", 
      'ACCESSION', $$s{ID};

    # annotations
    print $GBK "FEATURES             Location/Qualifiers\n";
    print $GBK "     source          1..",length($s->{SEQ}),"\n";
    if (exists $s->{ANNO}) {
      for my $f (@{ $s->{ANNO} }) {
        my $pos = $f->{begin}.'..'.$f->{end};
        $pos = "complement($pos)" if defined $f->{strand} && $f->{strand} eq '-';
        printf $GBK "     %-15s %s\n", $f->{ftype}, $pos;
        for my $t (keys %$f) {
          next if $GBK_SKIP{$t};
          my $q = $f->{$t} =~ m/^\d+$/ ? '' : '"';
          printf $GBK qq'%*s/%s=$q%s$q\n',
            21, '', $t, $f->{$t};
        }
      }  
    }
     
    # sequence
    print $GBK "ORIGIN\n";
    for (my $i=0; $i < $L ; $i+=60) {
      printf $GBK "%9d", $i+1;
      for (my $j=0; $j<60 && $i+$j < $L; $j+=10) {
        print $GBK " ", substr($$s{SEQ}, $i+$j, 10);
      }
      print $GBK "\n";
    }    

    # footer
    print $GBK "//\n";
    
  }
  close $GBK;
  return;
}

#..................................................

sub load_bed {
  my($fname, $opt) = @_;
  my @seq;
  my %by_id;
  open my $BED, '<', $fname or err("Could not read BED '$fname': $!");
  while (<$BED>) {
    next if m/^(#|track\b|browser\b|\s*$)/;
    chomp;
    my @bed = split m/\t/;
    err("Bad BED line (expected >= 3 columns): $_") if @bed < 3;
    my $id = $bed[0];
    if (!exists $by_id{$id}) {
      $by_id{$id} = { ID => $id, ANNO => [] };
      push @seq, $by_id{$id};
    }
    my %anno = (
      seqid => $id,
      ftype => 'region',
      begin => $bed[1] + 1,
      end   => $bed[2],
    );
    $anno{Name}   = $bed[3] if defined $bed[3] && length $bed[3];
    $anno{score}  = $bed[4] if defined $bed[4] && length $bed[4];
    $anno{strand} = $bed[5] if defined $bed[5] && length $bed[5];
    push @{ $by_id{$id}{ANNO} }, \%anno;
  }
  close $BED;
  return \@seq;
}

#..................................................
# take two hashes eg. from load_fasta and load_bed
# and merge them and check for seq-ID consistency

sub merge_seq_hashes {
  my($s, @os) = @_;
  my %by_id = map { $_->{ID} => $_ } @$s;
  for my $other (@os) {
    for my $rec (@$other) {
      my $id = $rec->{ID};
      err("Sequence ID '$id' not found when merging") unless exists $by_id{$id};
      my $target = $by_id{$id};
      if (exists $rec->{ANNO}) {
        push @{ $target->{ANNO} }, @{ $rec->{ANNO} };
      }
      for my $k (keys %$rec) {
        next if $k eq 'ID' || $k eq 'ANNO';
        $target->{$k} //= $rec->{$k};
      }
    }
  }
  return $s;
}

#..................................................

sub main {
#  my $s = read_fasta('small.fna', {lower=>1,ambig=>1});
  #print Dumper($s);
#  write_fasta('copy.fna', $s);    
#  write_gff3('copy.gff', $s);    
#  write_genbank('copy.gbk', $s);    
#  my $g = read_gff3('small.gff', {noseq=>1});
  #print Dumper($g);
#  write_genbank('gff.gbk', $g);
#  write_fasta('gff.fa', $g);
#  write_gff3('gff.gff', $g);
#  my $n = read_genbank('small.gbk');
#  print Dumper($n);
#  write_genbank('out.gbk', $n);
  return 0;
};

if (basename($0) eq 'SeqIO.pm') {
  exit main();
}

1;
