# Before "make install", this script should be runnable with "make test".
# After "make install" it should work as "perl t/Malformed.t".
#
# Regression tests for malformed files that used to make ExifTool loop
# forever, recurse without limit, or try to allocate a huge amount of
# memory.  Each case only checks that reading the file finishes.

BEGIN {
    $| = 1; print "1..7\n"; $Image::ExifTool::configFile = '';
    require './t/TestLib.pm'; t::TestLib->import();
}
END {print "not ok 1\n" unless $loaded;}

# test 1: Load the module(s)
use Image::ExifTool 'ImageInfo';
$loaded = 1;
print "ok 1\n";

use File::Temp qw(tempdir);
my $dir = tempdir(CLEANUP => 1);
my $testnum = 1;

sub writeFile($$)
{
    my ($name, $data) = @_;
    my $file = "$dir/$name";
    open(my $fh, '>', $file) or die "Can't write $file";
    binmode($fh);
    print $fh $data;
    close($fh);
    return $file;
}

# read a file, failing the test if it does not finish in 10 seconds
sub readFinishes($)
{
    my $file = shift;
    my $exifTool = Image::ExifTool->new;
    my $info;
    my $ok = eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        local $SIG{__WARN__} = sub { };
        alarm(10);
        $info = $exifTool->ImageInfo($file);
        alarm(0);
        1;
    };
    alarm(0);
    return $ok && $info;
}

sub atom($$)
{
    my ($type, $data) = @_;
    return pack('N', length($data) + 8) . $type . $data;
}

# test 2: Microsoft Xtra value with a stored length of zero
{
    ++$testnum;
    my $tag = 'WM/Title';
    # count, then a value length of zero and a value type
    my $value = pack('N', 0xffffffff) . pack('N', 0) . pack('n', 0);
    my $entry = pack('N', 8 + length($tag) + length($value)) .
                pack('N', length($tag)) . $tag . $value;
    my $data = atom('ftyp', 'isom' . pack('N', 0) . 'isom') .
               atom('moov', atom('udta', atom('Xtra', $entry)));
    my $file = writeFile('xtra.mp4', $data);
    print readFinishes($file) ? "ok $testnum\n" : "not ok $testnum\n";
}

# test 3: LNK 0xbeef extension block with a length of zero
{
    ++$testnum;
    my $header = pack('V', 0x4c) . "\x01\x14\x02" . ("\0" x 5) . "\xc0" .
                 ("\0" x 6) . "\x46" . pack('V', 1); # flags: has ID list
    $header .= "\0" x (0x4c - length($header));
    # item ID entry with a 0xbeef block at offset 8, length zero
    my $item = pack('v', 24) . "\x31" . ("\0" x 5) .
               pack('v', 0) . pack('v', 0) . pack('V', 0xbeef0004) .
               ("\0" x 6) . pack('v', 8);
    my $list = $item . pack('v', 0);
    my $file = writeFile('beef.lnk', $header . pack('v', length($list)) . $list);
    print readFinishes($file) ? "ok $testnum\n" : "not ok $testnum\n";
}

# test 4: Real metadata structure with a size of zero
{
    ++$testnum;
    # size, type, flags, value position, sub-property position,
    # number of sub-properties, name length, then the value length
    my $meta = 'RJMD' . ("\0" x 4) .
               pack('N7', 0, 0, 0, 28, 0, 0, 0) . pack('N', 0);
    my $footer = 'RMJE' . ("\0" x 4) . pack('N', length($meta));
    my $data = '.RMF' . pack('N', 0x12) . pack('n', 1) . ("\0" x 8);
    $data .= "\0" x (160 - length($data) - length($meta));
    $data .= $meta . $footer . ("\0" x 128);
    my $file = writeFile('meta.rm', $data);
    print readFinishes($file) ? "ok $testnum\n" : "not ok $testnum\n";
}

# test 5: binary PLIST array that references itself
{
    ++$testnum;
    my $data = 'bplist00' . "\xa1\x00" . "\x08" .
               ("\0" x 6) . "\x01\x01" .
               pack('Q>', 1) . pack('Q>', 0) . pack('Q>', 10);
    my $file = writeFile('self.plist', $data);
    print readFinishes($file) ? "ok $testnum\n" : "not ok $testnum\n";
}

# test 6: Rawzor header with huge gaps between the metadata sections
{
    ++$testnum;
    my $compressed;
    if (eval { require IO::Compress::Bzip2 }) {
        IO::Compress::Bzip2::bzip2(\('A' x 100) => \$compressed);
    }
    if (not defined $compressed) {
        print "ok $testnum # skip IO::Compress::Bzip2 not available\n";
    } else {
        my $gap = 1000000000000;
        my $origSize = $gap + 100;
        my $header = 'rawzor' . pack('v', 199) . pack('v', 199) .
                     pack('Q<', 0) . pack('Q<', $origSize) .
                     ("\0" x 12) . pack('Q<', 46);
        my $meta = pack('Q<', 100) . pack('Q<', $origSize) .
                   pack('Q<', $origSize) . pack('Q<', $origSize) .
                   ("\0" x 4) . pack('V', 100) . pack('V', length($compressed));
        my $file = writeFile('gap.rwz', $header . $meta . $compressed);
        print readFinishes($file) ? "ok $testnum\n" : "not ok $testnum\n";
    }
}

# test 7: recursive scan of a directory with a symbolic link cycle
{
    ++$testnum;
    my $root = "$dir/root";
    mkdir($root) or die "Can't create $root";
    writeFile('root/test.mov', atom('ftyp', 'qt  ' . pack('N', 0) . 'qt  '));
    if (not eval { symlink('..', "$root/a") and symlink('..', "$root/b") }) {
        print "ok $testnum # skip symbolic links not available\n";
    } else {
        my $out;
        my $ok = eval {
            local $SIG{ALRM} = sub { die "timeout\n" };
            alarm(10);
            $out = `$^X exiftool -r -s -s -s -FileName $root 2>/dev/null`;
            alarm(0);
            1;
        };
        alarm(0);
        my @found = defined $out ? grep { $_ eq 'test.mov' } split(/\n/, $out) : ();
        print($ok && @found == 1 ? "ok $testnum\n" : "not ok $testnum\n");
    }
}

done(); # end
