# Before "make install", this script should be runnable with "make test".
# After "make install" it should work as "perl t/MISB.t".

BEGIN {
    $| = 1; print "1..3\n"; $Image::ExifTool::configFile = '';
    require './t/TestLib.pm'; t::TestLib->import();
}
END {print "not ok 1\n" unless $loaded;}

# test 1: Load the module(s)
use Image::ExifTool 'ImageInfo';
use Image::ExifTool::Other;
$loaded = 1;
print "ok 1\n";

my $testname = 'MISB';
my $testnum = 1;

# tests 2/3: Extract information from MISB.ts and MISB2.ts
{
    my $infile;
    foreach $infile ('MISB.ts', 'MISB2.ts') {
        ++$testnum;
        my $exifTool = Image::ExifTool->new;
        $exifTool->Options(ExtractEmbedded => 1);
        my $info = $exifTool->ImageInfo("t/images/$infile");
        notOK() unless check($exifTool, $info, $testname, $testnum);
        print "ok $testnum\n";
    }
}

done(); # end
