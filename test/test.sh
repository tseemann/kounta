#!/usr/bin/env bats

setup () {
  name="kounta"
  bats_require_minimum_version 1.5.0
  dir=$(dirname "$BATS_TEST_FILENAME")
  cd "$dir"
  exe="$dir/../bin/$name"
}

@test "Script syntax check" {
  run -0 perl -c "$exe"
}
@test "Perl module syntax checks" {
  for mod in "$dir"/../perl5/Biotool/*.pm; do
    run -0 perl -I"$dir/../perl5" -c "$mod"
  done
}
@test "Version" {
  run -0 "$exe" --version
  [[ "$output" =~ "$name " ]]
}
@test "Help" {
  run -0 "$exe" --help
  [[ "$output" =~ "Build" ]]
}
@test "No parameters" {
  run ! "$exe"
}
@test "Bad option" {
  run ! "$exe" --doesnotexist
}
@test "Dangling option without value" {
  run ! "$exe" --out "$BATS_TEST_TMPDIR/out.tsv" --kmer
  [[ "$output" =~ "ERROR" ]]
}
@test "Non-positive numeric options rejected" {
  run ! "$exe" --kmer 0 --out "$BATS_TEST_TMPDIR/out.tsv" NC_002023.fna
  [[ "$output" =~ "ERROR" ]]
  run ! "$exe" --threads -1 --out "$BATS_TEST_TMPDIR/out.tsv" NC_002023.fna
  [[ "$output" =~ "ERROR" ]]
  run ! "$exe" --ram 0 --out "$BATS_TEST_TMPDIR/out.tsv" NC_002023.fna
  [[ "$output" =~ "ERROR" ]]
  run ! "$exe" --minfreq 0 --out "$BATS_TEST_TMPDIR/out.tsv" NC_002023.fna
  [[ "$output" =~ "ERROR" ]]
}
@test "Null input" {
  run ! "$exe" --out "$BATS_TEST_TMPDIR/out.tsv" /dev/null
  [[ "$output" =~ "ERROR" ]]
}
@test "Directory input rejected" {
  run ! "$exe" --out "$BATS_TEST_TMPDIR/out.tsv" "$dir"
  [[ "$output" =~ "ERROR" ]]
}
@test "Missing input file rejected" {
  run ! "$exe" --out "$BATS_TEST_TMPDIR/out.tsv" "$BATS_TEST_TMPDIR/does_not_exist.fna"
  [[ "$output" =~ "ERROR" ]]
}
@test "Empty FOFN rejected" {
  local fofn="$BATS_TEST_TMPDIR/empty.fofn"
  : > "$fofn"
  run ! "$exe" --out "$BATS_TEST_TMPDIR/out.tsv" --fofn "$fofn"
  [[ "$output" =~ "ERROR" ]]
}
@test "Full data set" {
  local out="$BATS_TEST_TMPDIR/full.tsv"
  run -0 "$exe" --kmer 7 --out "$out" *.fna
  [[ -s "$out" ]]
  head -n 1 "$out" | grep -q '^#KMER'
  head -n 1 "$out" | grep -q 'NC_002023.fna'
  grep -q '^AAAAAAA' "$out"
  # 10 .fna files + #KMER column = 11 columns
  local ncols
  ncols=$(head -n 1 "$out" | awk -F'\t' '{print NF}')
  [[ "$ncols" -eq 11 ]]
}
@test "Single input file" {
  local out="$BATS_TEST_TMPDIR/single.tsv"
  run -0 "$exe" --kmer 7 --out "$out" NC_002023.fna
  [[ -s "$out" ]]
  local hdr
  hdr=$(head -n 1 "$out")
  [[ "$hdr" == $'#KMER\tNC_002023.fna' ]]
  [[ $(wc -l < "$out") -gt 1 ]]
}
@test "FOFN with blank lines" {
  local fofn="$BATS_TEST_TMPDIR/list.fofn"
  local out="$BATS_TEST_TMPDIR/fofn.tsv"
  printf "\n%s/NC_002023.fna\n\n%s/NC_002204.fna\n\n" "$dir" "$dir" > "$fofn"
  run -0 "$exe" --kmer 7 --fofn "$fofn" --out "$out"
  [[ -s "$out" ]]
  local hdr
  hdr=$(head -n 1 "$out")
  [[ "$hdr" == $'#KMER\tNC_002023.fna\tNC_002204.fna' ]]
}
@test "Identical basenames in different directories" {
  mkdir -p "$BATS_TEST_TMPDIR/d1" "$BATS_TEST_TMPDIR/d2"
  cp NC_002023.fna "$BATS_TEST_TMPDIR/d1/same.fna"
  cp NC_002204.fna "$BATS_TEST_TMPDIR/d2/same.fna"
  local out="$BATS_TEST_TMPDIR/same.tsv"
  run -0 "$exe" --kmer 7 --out "$out" "$BATS_TEST_TMPDIR/d1/same.fna" "$BATS_TEST_TMPDIR/d2/same.fna"
  [[ -s "$out" ]]
  # Counts for the two distinct genomes must differ on at least one k-mer
  run -0 awk -F'\t' 'NR>1 && $2 != $3 { found=1; exit } END { exit !found }' "$out"
}
@test "Reused tempdir ignores stale .kmers files" {
  local tmp="$BATS_TEST_TMPDIR/reuse"
  local out="$BATS_TEST_TMPDIR/reuse.tsv"
  mkdir -p "$tmp"
  printf "ZZZZZZZ\t99\n" > "$tmp/stale.kmers"
  run -0 "$exe" --kmer 7 --tempdir "$tmp" --out "$out" NC_002023.fna
  ! grep -q '^ZZZZZZZ' "$out"
}
@test "Paths containing spaces" {
  mkdir -p "$BATS_TEST_TMPDIR/in dir" "$BATS_TEST_TMPDIR/out dir"
  cp NC_002023.fna "$BATS_TEST_TMPDIR/in dir/my sample.fna"
  local out="$BATS_TEST_TMPDIR/out dir/my result.tsv"
  run -0 "$exe" --kmer 7 --tempdir "$BATS_TEST_TMPDIR/tmp dir" --out "$out" "$BATS_TEST_TMPDIR/in dir/my sample.fna"
  [[ -s "$out" ]]
  head -n 1 "$out" | grep -q 'my sample.fna'
}
@test "FASTQ uppercase extension and minfreq" {
  local fq="$BATS_TEST_TMPDIR/reads.FQ"
  local out="$BATS_TEST_TMPDIR/fq.tsv"
  cat > "$fq" <<'EOF'
@r1
AAAAAAAACGT
+
IIIIIIIIIII
@r2
AAAAAAAACGT
+
IIIIIIIIIII
@r3
CCCCCCCGCAT
+
IIIIIIIIIII
EOF
  run -0 "$exe" --kmer 7 --minfreq 2 --out "$out" "$fq"
  [[ -s "$out" ]]
  grep -q '^AAAAAAA' "$out"
  ! grep -q '^CCCCCCC' "$out"
}
@test "Maxcount option validation and capping" {
  run ! "$exe" --maxcount 0 --out "$BATS_TEST_TMPDIR/out.tsv" NC_002023.fna
  [[ "$output" =~ "ERROR" ]]
  run ! "$exe" --maxcount 4294967296 --out "$BATS_TEST_TMPDIR/out.tsv" NC_002023.fna
  [[ "$output" =~ "ERROR" ]]
  local out="$BATS_TEST_TMPDIR/max1.tsv"
  run -0 "$exe" --kmer 7 --maxcount 1 --out "$out" NC_002023.fna
  [[ -s "$out" ]]
  # Every count in column 2 must be <= 1
  run -0 awk -F'\t' 'NR>1 && $2 > 1 { exit 1 }' "$out"
}
@test "Perl Biotool modules unit tests" {
  run -0 perl -I"$dir/../perl5" -w -e '
    use strict;
    use File::Temp qw(tempfile tempdir);
    use Biotool::Getopt;
    use Biotool::Binaries;
    use Biotool::SeqIO;
    use Biotool::Tabular;
    use Biotool::SysUtil;

    # Getopt: bool, counter, negative int, hyphen value, float, --
    @ARGV = ("--flag", "--cnt", "--cnt", "--num", "-5", "--out", "-x.tsv", "--flt", "1e-5", "--", "--pos");
    my $opt = Biotool::Getopt->getopt(
      { name => "t", version => "1", desc => "d" },
      {
        flag => { type => "bool", default => 0 },
        cnt  => { type => "counter", default => 0 },
        num  => { type => "int", default => 0 },
        out  => { type => "file" },
        flt  => { type => "float" },
      }
    );
    die "bool" unless $opt->{flag} == 1;
    die "cnt"  unless $opt->{cnt} == 2;
    die "num"  unless $opt->{num} == -5;
    die "out"  unless $opt->{out} eq "-x.tsv";
    die "flt"  unless $opt->{flt} eq "1e-5";
    die "--"   unless $opt->{ARGV}[0] eq "--pos";

    # Binaries: which_exe returns undef for missing or directory
    die "which_exe missing" if defined which_exe("nonexistent_bin_xyz_123");
    my $d = tempdir(CLEANUP => 1);
    mkdir "$d/dirbin";
    chmod 0755, "$d/dirbin";
    local $ENV{PATH} = "$d:$ENV{PATH}";
    die "which_exe dir" if defined which_exe("dirbin");

    # Tabular: standalone and class calls
    my ($tfh, $tfile) = tempfile(UNLINK => 1);
    close $tfh;
    matrix_to_tsv($tfile, [[1,2],[3,4]]);
    my $m = tsv_to_matrix($tfile);
    die "tabular" unless $m->[1][1] == 4;

    # SeqIO: FASTA empty seq + width wrap + BED + merge
    my ($ffh, $ffile) = tempfile(UNLINK => 1, SUFFIX => ".fa");
    print $ffh ">empty\n>s1\n" . ("ACGT" x 10) . "\n";
    close $ffh;
    my $seqs = Biotool::SeqIO::load_sequence($ffile);
    die "read_fasta" unless @$seqs == 2 && $seqs->[0]{SEQ} eq "";
    my ($bfh, $bfile) = tempfile(UNLINK => 1, SUFFIX => ".bed");
    print $bfh "s1\t0\t10\tfeat1\t100\t+\n";
    close $bfh;
    my $bed = Biotool::SeqIO::load_bed($bfile);
    Biotool::SeqIO::merge_seq_hashes($seqs, $bed);
    die "merge" unless $seqs->[1]{ANNO}[0]{Name} eq "feat1";

    # SysUtil: sys_cpus returns positive integer
    my $cpus = sys_cpus();
    die "sys_cpus" unless $cpus =~ /^\d+$/ && $cpus >= 1;
  '
}
