#------------------------------------------------------------------------------
# File:         JXL.pm
#
# Description:  Read/write JPEG XL meta information
#
# Revisions:    2026-12-16 - P. Harvey Created
#
# References:   https://github.com/libjxl/libjxl
#------------------------------------------------------------------------------

package Image::ExifTool::JXL;

use strict;
use vars qw($VERSION);
use Image::ExifTool qw(:DataAccess :Utils);
use Image::ExifTool::Jpeg2000;

$VERSION = '1.00';

sub ProcessJXLCodestream($$;$);
sub Process_jbrd($$$);

# tag names for metadata box types
my %tagName = ( 'Exif' => 'EXIF', 'xml ' => 'XMP' );

# the Extra tag that reports 'jbrd' existence and allows deletion
my $jbrdExtraTag = $Image::ExifTool::Extra{JPEGReconstructionData};

%Image::ExifTool::JXL::Main = (
    GROUPS => { 0 => 'Jpeg2000', 1 => 'JXL', 2 => 'Image' },
    NOTES => 'Information extracted from a JPEG XL codestream.',
    VARS => { ID_FMT => 'none' },
    PROCESS_PROC => \&ProcessJXLCodestream,
    ImageWidth => { },
    ImageHeight => { },
    Orientation => {
        Name => 'Orientation',
        PrintConv => {
            1 => 'Horizontal (normal)',
            2 => 'Mirror horizontal',
            3 => 'Rotate 180',
            4 => 'Mirror vertical',
            5 => 'Mirror horizontal and rotate 270 CW',
            6 => 'Rotate 90 CW',
            7 => 'Mirror horizontal and rotate 90 CW',
            8 => 'Rotate 270 CW',
        },
    },
);

# tags extracted from the 'jbrd' box
%Image::ExifTool::JXL::jbrd = (
    PROCESS_PROC => \&Process_jbrd,
    WRITE_PROC => \&Process_jbrd,
    NOTES => q{
        Tags extracted from the JXL JPEG Bitstream Reconstruction Data ('jbrd' box).
        Note that the algorithm for storing metadata in a JXL file changes
        completely if the file contains a jbrd box before the main image.  With
        these files, the main EXIF and XMP are stored in the normal Exif/xml or
        compressed brob boxes only until they reach the size limit of a JPEG
        segment.  Beyond this, extended EXIF and XMP are stored in the compressed
        Brotli stream of the jbrd box, along with JPEG Comments and other APP data
        (except ICC Profiles which are stored in the JPEG XL codestream and not
        writable by ExifTool).

        The ExifTool support for a jbrd-JXL file is thus the same as for a JPEG
        file, and any edits made to the JXL by ExifTool will be propagated to the
        JPEG file if converted back using the djxl utility.

        By default the jbrd box is preserved when deleting all metadata (eg
        C<-all=>). However, the jbrd box itself may be deleted while preserving
        EXIF, XMP and ICC by deleting the Extra JPEGReconstructionData tag (eg.
        C<-JPEGReconstructionData=> on the command line). This deletes the JPEG
        reconstruction data and returns the JXL to a "normal" metadata layout rather
        than the insane jbrd-JXL structure.
    },
    VARS => { ID_FMT => 'none' },
    # (for documentation purposes only)
    JpegData => { SubDirectory => { TagTable => 'Image::ExifTool::JPEG::Main' } },
);

#------------------------------------------------------------------------------
# Get bits from current position in data block (least-significant bit first)
# Inputs: 0) Bits object (Pos,DataPt), 1) number of bits to read
# Returns: value on success, or 0 on failure and sets Error in bits object
sub GetBits($$)
{
    my ($bits, $num) = @_;
    return 0 unless $num;
    my $end = int(($$bits{Pos} + $num - 1) / 8); # end byte
    if ($end >= length(${$$bits{DataPt}})) {
        $$bits{Pos} += $num;
        $$bits{Error} = 1;
        return 0;
    }
    my $i = int($$bits{Pos} / 8);   # index to current byte in data block
    my $b = $$bits{Pos} - $i * 8;   # position of current bit (0=lsb, 7=msb)
    $$bits{Pos} += $num;
    my $byte = Get8u($$bits{DataPt}, $i);
    my ($val, $j) = (0, 0);
    for (;;) {
        my $n = $num;
        $n = 8 - $b if $n + $b > 8; # limit to num bits available in this byte
        $num -= $n;
        my $mask = (0xff << $b) & (0xff >> (8 - $b - $n));
        $val |= ($byte & $mask) << ($j - $b);
        last unless $num;
        $j += $n;   # number of bits written
        ($byte, $b) = (Get8u($$bits{DataPt}, ++$i), 0);  # step to next byte
    }
    return $val;
}

#------------------------------------------------------------------------------
# Set bits at current position in data block (least-significant bit first)
# Inputs: 0) Bits object (Pos,DataPt), 1) number of bits to set, 2) value
# Returns: true on success and writes the bit stream to DataPt
sub SetBits($$$)
{
    my ($bits, $num, $val) = @_;
    $val >= (1 << $num) and $$bits{Error} = 1, return 0;
    return 1 unless $num;
    my $i = int($$bits{Pos} / 8);
    my $b = $$bits{Pos} - $i * 8;
    $$bits{Pos} += $num;
    my $dataPt = $$bits{DataPt};
    my $byte = $i < length($$dataPt) ? Get8u($dataPt, $i) : 0;
    my $j = 0;  # number of bits written
    for (;;) {
        my $n = $num;
        $n = 8 - $b if $n + $b > 8;     # num bits to write in this byte
        $num -= $n;                     # num bits remaining to write
        my $mask = (0xff << $b) & (0xff >> (8 - $b - $n)); # mask for bits to set
        # add bits to current byte
        $byte |= ($val << ($b - $j)) & $mask;
        if ($i < length($$dataPt)) {
            Set8u($byte, $dataPt, $i);
        } else {
            $$dataPt .= chr($byte);
        }
        last unless $num;
        $j += $n;
        ++$i;
        ($byte, $b) = (0, 0);   # start a new byte
    }
    return 1;
}

#------------------------------------------------------------------------------
# Skip bits in data block
# Inputs: 0) Bits object (Pos,DataPt), 1) number of bits to skip
# Returns: new bit position
sub SkipBits($$)
{
    my ($bits, $num) = @_;
    $$bits{Pos} += $num;
}

#------------------------------------------------------------------------------
# Read bits with a 4-choice bit selector
# Inputs: 0) Bits object (Pos,DataPt), 1-4) array refs for [n,offset] selections,
# Returns: value or 0 on error and sets Error flag
sub GetSel4($;@)
{
    my ($bits, @a) = @_;
    my $sel = GetBits($bits, 2);
    $a[$sel] or $$bits{Error} = 1, return 0;
    my ($num, $add) = @{$a[$sel]};
    return GetBits($bits, $num) + $add;
}

#------------------------------------------------------------------------------
# Set bits with a 4-choice bit selector
# Inputs: 0) Bits object (Pos,DataPt), 1-4) selections, 5) value
# Returns: 1 on success and sets bits in bitstream, otherwise sets $$bits{Error}
sub SetSel4($$;@)
{
    my ($bits, @a) = @_;
    my $sel;
    for ($sel=0; $sel<4; ++$sel) {
        my ($num, $add) = @{$a[$sel]};
        next if $a[4] < $add or $a[4] >= (1 << $num) + $add;
        SetBits($bits, 2, $sel);
        SetBits($bits, $num, $a[4] - $add);
        return 1;
    }
    $$bits{Error} = 1;
    return 0;
}

#------------------------------------------------------------------------------
# Copy bits from one bitstream to another
# Inputs: 0) destination bitstream, 1) source bitstream,
#         2) source start bit (default 0), 3) source end bit (default current Pos)
# Notes: If bit positions are omitted, copies all bits from source up to current Pos
sub CopyBits($$;$$)
{
    my ($dst, $src, $pos, $end) = @_;
    $pos = 0 unless defined $pos;
    $end = $$src{Pos} unless defined $end;
    $$src{Pos} = $pos;
    while ($pos < $end) {
        my $n = $end - $pos;
        $n = 32 if $n > 32; # copy max 32 bits at once
        SetBits($dst, $n, GetBits($src, $n));
        $pos += $n;
    }
    $$dst{Error} = 1 if $$src{Error};   # propagate errors
}

#------------------------------------------------------------------------------
# Brotli compress data
# Inputs: 0) ExifTool ref, 1) data ref, 2) data type
# Returns: 1 on success
# - returns uncompressed Brotli stream for jbrd box if library not available
sub BrotliCompress($$$)
{
    my ($et, $dataPt, $type) = @_;
    my ($err, $dat);
    # handle simple case of compressing zero-length data
    unless (length $$dataPt) {
        $$dataPt = "\x3b";  # terminator with is_last and is_last_empty bits set
        return 1;
    }
    if (not eval { require IO::Compress::Brotli }) {
        $err = 'Install IO::Compress::Brotli to write Brotli-compressed jbrd-JXL';
    } else {
        eval { $dat = IO::Compress::Brotli::bro($$dataPt) };
        not $@ and $dat and $$dataPt = $dat, return 1;
        $err = 'Compress error. Try updating to IO::Compress::Brotli 0.004 or later';
    }
    $et->Warn($err);
    return 0 unless $type eq 'jbrd'; # (other types will revert back to 'Exif' or 'xml ' box)
    length($$dataPt) > 0x1000000 and $et->Error('Exceeded jbrd size limit'), return 0;

    # build Brotli header for uncompressed data
    my $hdr = '';
    my $bits = { Pos => 0, DataPt => \$hdr };
    SetBits($bits, 4, 0x0b);    # wbits
    SetBits($bits, 1, 0);       # is_last
    SetSel4($bits, [16,0], [20,0], [24,0], [32,0], length($$dataPt) - 1);
    SetBits($bits, 1, 1);       # is_uncompressed
    $$dataPt = $hdr . $$dataPt . "\x03";  # 0x03 is the end marker
    return 1;
}

#------------------------------------------------------------------------------
# Uncompress Brotli data
# Inputs: 0) ExifTool ref, 1) data ref, 2) data type, 3) max uncompressed length
# Returns: 1 on success
sub BrotliUncompress($$$;$)
{
    my ($et, $dataPt, $type, $maxLen) = @_;
    my ($err, $dat);
    # handle trivial case of compressed zero-length data
    length($$dataPt)==1 and (ord($$dataPt) & 0x30)==0x30 and $$dataPt = '', return 1;
    if (not eval { require IO::Uncompress::Brotli }) {
        $err = 'Install IO::Uncompress::Brotli to process Brotli-compressed jbrd-JXL';
    } else {
        $maxLen or $maxLen = 100000000;
        eval { $dat = IO::Uncompress::Brotli::unbro($$dataPt, $maxLen) };
        $@ or $$dataPt = $dat, return 1;
        $err = 'Uncompress error. Try updating to IO::Uncompress::Brotli 0.004 or later';
    }
    for (;;) {
        # check for uncompressed data and return it if possible
        my $bits = { Pos => 4, DataPt => $dataPt }; # (4 to skip WBITS)
        last if GetBits($bits, 1);  # is_last?
        my $len = GetSel4($bits, [16,0], [20,0], [24,0], [0,-1]) + 1;
        last unless $len > 0 and GetBits($bits, 1); # is_uncompressed
        my $pos = int(($$bits{Pos} + 7) / 8);
        last if $pos + $len + 1 != length $$dataPt;
        $$dataPt = substr($$dataPt, $pos, $len);
        return 1;
    }
    $$et{IsWriting} ? $et->Error($err) : $et->Warn($err);
    return 0;
}

#------------------------------------------------------------------------------
# Write 'Exif' and 'xml ' metadata boxes, or compressed 'brob' if specified
# Inputs: 0) ExifTool ref, 1) output buffer ref, 2) box metadata hash ref
# Returns: 1 on success
sub WriteMetaBoxes($$$)
{
    my ($et, $outfile, $boxMeta) = @_;
    my $type;
    foreach $type ('Exif', 'xml ') {
        my $meta = $$boxMeta{$type} or next;
        my $pt = $$meta{DataPt} or next;
        $$pt = "\0\0\0\0" . $$pt if $type eq 'Exif';  # add header if necessary
        my $compress = $$et{OPTIONS}{Compress};
        unless (defined $compress) {
            # default is to keep it compressed if it was in a brob box
            $compress = 1 if $$meta{BoxID} and $$meta{BoxID} eq 'brob';
        }
        if ($compress and BrotliCompress($et, $pt, $type)) {
            Write($outfile, pack('N',length($$pt)+12), 'brob', $type, $$pt) or return 0;
            $et->VPrint(0, "  Writing Brotli-compressed $tagName{$type}\n");
        } else {
            Write($outfile, pack('N',length($$pt)+8), $type, $$pt) or return 0;
            $et->VPrint(0, "  Writing $tagName{$type}\n");
        }
    }
    return 1;
}

#------------------------------------------------------------------------------
# Write new jbrd box and associated metadata boxes
# Inputs: 0) ExifTool ref, 1) output buffer ref, 2) source JPEG ref
# Returns: 1 on success
sub Write_jbrd($$$)
{
    my ($et, $outfile, $dataPt) = @_;
    my $dataLen = length $$dataPt;
    my $jbrd = $$et{jbrdInfo} or return 0;
    my ($jbrdDat, $appDat, $comDat) = ('', '', '');
    my $bits = { Pos => 0, DataPt => \$jbrdDat }; # new jbrd bitstream
    my $appBits = { Pos => 0, DataPt => \$appDat };
    my $comBits = { Pos => 0, DataPt => \$comDat };
    my ($payload, $comments) = ('', '');
    # scan through the JPG segments and build APP/COM segment
    my $pos = 2; # (skip JPEG SOI)
    my $boxMeta = $$jbrd{BoxMeta} || { };
    my ($marker, $type, $seg);
#
# Iterate through the segments of the edited JPEG, creating bit objects for each
# section of the jbrd bitstream that may change, and generating a new payload
#
    SetBits($bits, 1, $$jbrd{GreyFlag});
    while ($pos+1 < $dataLen) {
        substr($$dataPt, $pos, 1) eq "\xff" or return 0;
        $marker = ord substr($$dataPt, $pos+1, 1);
        $pos += 2;
        last if $marker == 0xd9;
        $marker == 0xda and $pos += 15, next;   # (ignore SOS)
        # (only markers 0xfe and 0xe0-0xef remain)
        SetBits($bits, 6, $marker - 0xc0);
        my $n = $dataLen - $pos;
        return 0 if $n < 2; # (internal error)
        my $tmp = substr($$dataPt, $pos, $n < 32 ? $n : 32); # get start of segment
        $n = unpack('n', $tmp);
        return 0 if $pos + $n > $dataLen;
        if ($marker == 0xfe) {
            $comments .= substr($$dataPt, $pos-1, $n+1);
            SetBits($comBits, 16, $n); # (length - 1)
        } elsif ($tmp =~ /^..Exif\0\0/s and not
            ($$boxMeta{Exif} and $$boxMeta{Exif}{DataPt})) # (first one is main)
        {
            my $dat = substr($$dataPt, $pos + 8, $n - 8); # main EXIF
            $$boxMeta{Exif}{DataPt} = \$dat;
            SetSel4($appBits, [0,0], [0,1], [1,2], [2,4], 2);
            # (interesting: length is calculated as if it is stored as an
            # unknown APP segment, even though it isn't.  Same for XMP)
            # +9 for APP 0xe1, size word and "Exif\0\0" header (0xff not stored)
            # -1 because appLens are stored with as the value - 1
            SetBits($appBits, 16, length($dat) + 9 - 1);
        } elsif ($tmp =~ /^..$Image::ExifTool::xmpAPP1hdr/s) {
            my $hlen = length $Image::ExifTool::xmpAPP1hdr;
            my $dat = substr($$dataPt, $pos + 2 + $hlen, $n - 2 - $hlen); # main XMP
            $$boxMeta{'xml '}{DataPt} = \$dat;
            SetSel4($appBits, [0,0], [0,1], [1,2], [2,4], 3);
            SetBits($appBits, 16, length($dat) + 3 + $hlen - 1);
        } else {
            # extended EXIF/XMP and other unknown APP segments
            $payload .= substr($$dataPt, $pos-1, $n+1);
            SetSel4($appBits, [0,0], [0,1], [1,2], [2,4], 0);
            SetBits($appBits, 16, $n); # (length - 1)
        }
        $pos += $n;
        return 0 if $pos+2 > $dataLen;
    }
    # add back ICC segments (order doesn't matter -- easiest to just put them last)
    foreach $seg (@{$$jbrd{Segment}}) {
        next unless $$seg[0] eq '1';
        SetBits($bits, 6, 0xee - 0xc0); # ICC segment
        SetSel4($appBits, [0,0], [0,1], [1,2], [2,4], 1);
        SetBits($appBits, 16, $$seg[2] - 1);
    }
    # add comments after APP segments in payload
    $payload .= $comments;
    # write remaining JPEG markers to list
    foreach $marker (@{$$jbrd{Markers}}) {
        next if $marker == 0xd8 or $marker == 0xfe or ($marker & 0xf0) == 0xe0;
        SetBits($bits, 6, $marker - 0xc0);
    }
    # add intermarker and trailer data to jbrd payload
    $payload .= $$jbrd{Intermarkers} if defined $$jbrd{Intermarkers};
    my $tailLen = $dataLen - $pos;
    $payload .= substr($$dataPt, $pos) if $tailLen;
    # Brotli-compress the completed payload
    BrotliCompress($et, \$payload, 'jbrd') or return 0;
#
# Combine all edited fields of the bitstream with the sections of the old
# bitstream that didn't change, then add the Brotli payload and write to file
#
    my $srcBits = { Pos => 0, DataPt => $$jbrd{DataPt} }; # original jbrd bitstream
    my $bitPos = $$jbrd{BitPos};    # list of key bit positions in source bitstream
    CopyBits($bits, $appBits);      # add AppMarker table
    CopyBits($bits, $comBits);      # comment lengths
    # copy unchanged bits up to tail length
    CopyBits($bits, $srcBits, $$bitPos[0], $$bitPos[1]);
    SetSel4($bits, [0,0], [8,1], [16,257], [22,65793], $tailLen); # set tail length
    CopyBits($bits, $srcBits, $$bitPos[2], $$bitPos[3]); # copy remaining bits
    $$bits{Error} and return 0;
    $jbrdDat .= $payload;           # add Brotli-compressed payload stream
    Write($outfile, pack('N',length($jbrdDat)+8), 'jbrd', $jbrdDat) or return 0;
    $et->VPrint(0, "$$et{INDENT}Rewriting JPEGReconstructionData\n");
#
# Finally, write the main EXIF and XMP, compressing if required
#
    WriteMetaBoxes($et, $outfile, $boxMeta);
    return 1;
}

#------------------------------------------------------------------------------
# Finish processing jbrd-related metadata by rebuilding the JPEG then processing it
# Inputs: 0) ExifTool ref, 1) dirInfo ref
# Returns: 1 on success
sub Finish_jbrd($$)
{
    my ($et, $dirInfo) = @_;
    my $outfile = $$dirInfo{OutFile};
#
# We have already processed jbrd and EXIF/XMP, and generated an ExifTool
# jbrdInfo member with the following elements:
#   DataPt - original jbrd box data
#   Markers - list of JPEG markers
#   BitPos - bit positions: 0) end of comLens, 1/2) start/end of tailLen, 3) bitstream end
#   Intermarkers - intermarker data from uncompressed jbrd payload
#   Trailer - tail data from uncompressed jbrd payload
#   Segment - list of APP/COM segments: [type,payOff,payLen,data]
#   BoxMeta - hash for 'xml ' and 'Exif' box DataPt and BoxID (may be compressed 'brob')
#
    my ($type, $seg, $err);
    my $oldChanged = $$et{CHANGED};
    my $jbrd = $$et{jbrdInfo} or return 0;
    my $verbose = $$et{IsWriting} ? 0 : $$et{OPTIONS}{Verbose};
    my @boxList = ( [ 'jbrd', $$jbrd{DataPt} ] ); # list of boxes to write if nothing changes
#
# Construct a JPEG file with metadata from the 'Exif' and 'xml ' boxes
# and the extended EXIF/XMP and COM segments from the 'jbrd' box Brotli data
#
    my $del_jbrd = $$et{IsWriting} && $et->GetNewValueHash($jbrdExtraTag);
    my $jpg = "\xff\xd8";
    my $boxMeta = $$jbrd{BoxMeta} || { };
    my $del = $$et{DEL_GROUP};
    foreach $type ('Exif', 'xml ') {
        my $meta = $$boxMeta{$type} or next;
        if ($$del{'*'} or $$del{$tagName{$type}}) {
            $et->VPrint(0, "  Deleting $tagName{$type}\n");
            delete $$boxMeta{$type};
            ++$$et{CHANGED};
        } else {
            my $dataPt = $$meta{DataPt};
            delete $$meta{DataPt};
            push @boxList, [ $$meta{BoxID}, $dataPt ];
            if ($$meta{BoxID} eq 'brob') {
                my $dat = substr($$dataPt, 4);
                BrotliUncompress($et, \$dat, $type) or last;
                $dataPt = \$dat;
                if ($verbose > 2) {
                    my $n = length $dat;
                    $et->VPrint(0, "$$et{INDENT} Uncompressed Brotli '${type}' box ($n bytes):\n");
                    $et->VerboseDump(\$dat);
                }
            }
            if (length $$dataPt > 65533 and not $del_jbrd) {
                my $str = "Box '${type}' too large for recoverable JPG";
                $outfile ? $et->Error($str) : $et->Warn($str);
                last;
            }
            if ($type eq 'Exif') {
                length($$dataPt) < 4 and $et->Warn('Short Exif data'), next;
                my $n = unpack('N', $$dataPt) + 4;
                length($$dataPt) < $n and $et->Warn('Bad Exif header'), next;
                my $len = length($$dataPt) + 8 - $n;
                if ($del_jbrd) {
                    # deleting jbrd box, so assemble full EXIF
                    my $buff = substr($$dataPt,$n);
                    $$meta{DataPt} = \$buff;
                } else {
                    $len > 65535 and $et->Warn('Exif too large'), last;
                    $jpg .= "\xff\xe1" . pack('n',$len) . "Exif\0\0" . substr($$dataPt,$n);
                }
            } elsif ($del_jbrd) {
                $$meta{DataPt} = $dataPt;
                $et->SetNewValue(ForceWrite => 'XMP'); # (to reassemble into a single packet)
            } else {
                my $hdr = $Image::ExifTool::xmpAPP1hdr;
                my $len = length($$dataPt) + 2 + length($hdr);
                $len > 65535 and $et->Warn('XMP too large'), last;
                $jpg .= "\xff\xe1" . pack('n',$len) . $hdr . $$dataPt;
            }
        }
        # add (or delete) corresponding extended segments
        foreach $seg (@{$$jbrd{Segment}}) {
            next unless $$seg[0] eq '0' and not $$del{'*'};
            next unless $type eq 'Exif' and $$seg[3] =~ /^\xff\xe1..Exif\0\0/s or
                $type eq 'xml ' and $$seg[3] =~ /^\xff\xe1..$Image::ExifTool::xmpExtAPP1hdr/s;
            if ($$del{$tagName{$type}}) {
                $et->VPrint(0, "  Deleting extended $tagName{$type}\n");
                ++$$et{CHANGED};
            } elsif ($del_jbrd) {
                # deleting jbrd box, so assemble EXIF/XMP for separate processing
                # (blindly assemble extended XMP boxes. will work  most of the time)
                ${$$meta{DataPt}} .= substr($$seg[3], $type eq 'Exif' ? 10 : 79);
            } else {
                $jpg .= $$seg[3];
            }
            $$seg[0] = -1; # (don't write later)
        }
    }
#
# We didn't reconstruct the JPEG if we are deleting the 'jbrd' box.
# Instead we accumulated the EXIF/XMP together with their extended segments.
# Process these and write them as standalone 'Exif' and 'xml ' boxes.
#
    if ($del_jbrd) {
        $et->VPrint(0, '  Deleting JPEGReconstructionData');
        # we are deleting the 'jbrd' box -- process EXIF/XMP and write without segmenting
        foreach $type ('Exif', 'xml ') {
            my $meta = $$boxMeta{$type} or next;
            next unless $$meta{DataPt};
            my %dirInfo = ( DirName => $tagName{$type}, DataPt => $$meta{DataPt} );
            my ($tbl, $proc);
            if ($type eq 'Exif') {
                $tbl = GetTagTable('Image::ExifTool::Exif::Main');
                $proc = \&Image::ExifTool::WriteTIFF;
            } else {
                $tbl = GetTagTable('Image::ExifTool::XMP::Main');
            }
            my $dat = $et->WriteDirectory(\%dirInfo, $tbl, $proc);
            my $pt = defined $dat ? \$dat : $$meta{DataPt};
            length $$pt or delete $$boxMeta{$type}, next;
            $$meta{DataPt} = $pt;
        }
        WriteMetaBoxes($et, $outfile, $boxMeta);
        ++$$et{CHANGED};
        delete $$et{jbrdInfo};
        return 1;
    }
#
# Continue rebuilding JPEG
#
    # add/delete comment segments
    my %deleted;
    foreach $seg (@{$$jbrd{Segment}}) {
        next unless $$seg[0] eq 'COM';
        ($$del{File} or $$del{'*'}) and $deleted{COM} = 1, next;
        $jpg .= $$seg[3];
    }
    # add/delete remaining APP segments
    foreach $seg (@{$$jbrd{Segment}}) {
        next unless $$seg[0] eq '0';
        $$del{'*'} and $deleted{APP} = 1, next;
        $jpg .= $$seg[3];
    }
    if (%deleted) {
        my $str = join ' and ', reverse sort keys %deleted;
        $et->VPrint(0, "  Deleting $str segments\n");
        ++$$et{CHANGED};
    }
    # finish the JPG file (dummy SOS is necessary to trigger scan for trailers)
    $jpg .= "\xff\xda\x00\x0c\x03\x01\x00\x02\x11\x03\x11\x00\x3f\x00\xb3\x00\x1f\xff\xd9";
    if (defined $$jbrd{Trailer}) { # add trailer
        if ($$del{Trailer} or $$del{'*'}) {
            $et->VPrint(0, "  Deleting Trailer\n");
            ++$$et{CHANGED};
        } else {
            $jpg .= $$jbrd{Trailer};
        }
        delete $$jbrd{Trailer};
    }
    my %dirInfo = ( DataPt => \$jpg, DirName => 'jbrd' );
    local $$et{FILE_TYPE} = 'JPEG';
    local $$et{PROCESSED} = { };
    local $$et{INDENT} = '  ';

    if ($outfile) {
        $dirInfo{RAF} = File::RandomAccess->new(\$jpg);
        my $outJpeg = '';
        $dirInfo{OutFile} = \$outJpeg;
        # temporarily set Compact NoPadding flag if this will be Brotli-compressed
        local $$et{OPTIONS}{Compact}{NoPadding} = $$et{OPTIONS}{Compact}{NoPadding};
        if ($$et{OPTIONS}{Compress} or $$boxMeta{'xml '} and $$boxMeta{'xml '}{BoxID} eq 'brob') {
            $$et{OPTIONS}{Compact}{NoPadding} = 1;
        }
        local $$et{PATH} = [ 'JPEG' ];
        $et->VPrint(0,"---- Reconstructed JPEG ----\n");
        $et->WriteJPEG(\%dirInfo) == 1 or $err = 1;
        $et->VPrint(0,"----------------------------\n");
        if ($oldChanged == $$et{CHANGED}) {
            # nothing changed, so copy original jbrd/Exif/xml boxes
            foreach (@boxList) {
                Write($outfile, $$_[0], pack('N',length ${$$_[1]}), ${$$_[1]}) or $err = 1;
            }
        } else {
            undef @boxList; # free some memory
            # generate new jbrd from this JPEG and write jbrd/Exif/xml boxes
            Write_jbrd($et, $outfile, \$outJpeg) or $et->Error('Error writing jbrd box');
        }
        $err and $et->Error('Write error');
    } elsif (length($jpg) > 21) {  # does JPEG contain any metadata?
        delete $$et{jbrdInfo}; # (in case JPEG contains embedded Jpeg2000 information)
        $et->VPrint(0,"---- Reconstructed JPEG ----\n");
        $et->ProcessJPEG(\%dirInfo);
        $et->VPrint(0,"----------------------------\n");
    } else {
        $et->VPrint(0,"  | |  (no metadata for reconstructed JPEG)\n");
    }
    delete $$et{jbrdInfo};    # process the rest of the file normally
    return 1;
}

#------------------------------------------------------------------------------
# Read JPEG reconstruction data ('jbrd' box)
# Inputs: 0) ExifTool ref, 1) dirInfo ref, 2) tag table ref (not used)
# Returns: 1 on success
sub Process_jbrd($$$)
{
    my ($et, $dirInfo, $tagTbl) = @_;
    return 1 unless $et; # (dummy access to load the module)
    my $isWriting = $$et{IsWriting};
    my $jbrd = $$et{jbrdInfo} or return 0;
    my $bits = { DataPt => $$dirInfo{DataPt}, Pos => 0 };
    my %numMarkers = ( 0xe0=>0, 0xfe=>0, 0xda=>0, 0xff=>0 );
    my ($i, @markers, @jpgSeg, @jbrdBitPos, $numComp, $seg, $verbose);
#
# Read the jbrd bitstream
#
    if ($isWriting) {
        $verbose = 0;
    } else {
        $verbose = $$et{OPTIONS}{Verbose};
        $et->VerboseDir('JPEGReconstructionData');
        $et->FoundTag(JPEGReconstructionData => 'Exists');
    }
    $$jbrd{GreyFlag} = GetBits($bits, 1);
    for (;;) {
        my $marker = 0xc0 + GetBits($bits, 6);
        push @markers, $marker;
        last if $marker == 0xd9;
        $marker = 0xe0 if ($marker & 0xf0) == 0xe0;
        $numMarkers{$marker} = ($numMarkers{$marker} || 0) + 1;
    }
    if ($verbose) {
        my %names = ( 0xff => '0xff' );
        $names{0xe0 + $_} = "APP$_" foreach 1..15;
        my @m = map { $Image::ExifTool::jpegMarker{$_} || $names{$_} || 'UNK' } @markers;
        $et->VPrint(0, "$$et{INDENT}JPEG Markers: @m\n");
    }
    my $payLen = 0;
    for ($i=0; $i<$numMarkers{0xe0}; ++$i) {
        # type: 0=unknown, 1=ICC, 2=EXIF, 3=XMP
        my $type = GetSel4($bits, [0,0], [0,1], [1,2], [2,4]);
        my $len = GetBits($bits, 16) + 1; # stored data length (0xff not stored)
        # unknown app segments are stored in jbrd payload
        push @jpgSeg, [ $type, $payLen, $len ];
        if ($verbose) {
            my $str = { 0=>'APP', 1=>'ICC', 2=>'EXIF', 3=>'XMP' }->{$type} || $type;
            my $pstr = $type == 0 ? " pos=$payLen" : '';
            $et->VPrint(1, sprintf("%s%s segment:%s len=%d\n",$$et{INDENT},$str,$pstr,$len));
        }
        $payLen += $len if $type == 0;
    }
    for ($i=0; $i<$numMarkers{0xfe}; ++$i) {
        my $len = GetBits($bits, 16) + 1;   # comment length(s)
        push @jpgSeg, [ 'COM', $payLen, $len ];
        $et->VPrint(1, sprintf("%sCOM segment: pos=0x%x len=%d\n",$$et{INDENT},$payLen,$len)) if $verbose;
        $payLen += $len;
    }
    push @jbrdBitPos, $$bits{Pos};  # 0) bit position at end of COM lengths
    my $numQuant = GetBits($bits, 2) + 1;
    SkipBits($bits, 4 * $numQuant);  # skip quantTables
    my $compType = GetBits($bits, 2);
    if ($compType == 3) {
        $numComp = GetBits($bits, 2) + 1;
        SkipBits($bits, 8) foreach 1..$numComp; # component ID's
    } elsif ($compType == 0) {
        $numComp = 1;
    } else {
        $numComp = 3;
    }
    SkipBits($bits, 2 * $numComp);  # skip component Q indices
    my $numHuff = GetSel4($bits, [0,4], [3,2], [4,10], [6,26]);
    for ($i=0; $i<$numHuff; ++$i) {
        SkipBits($bits, 4);  # ac,id,last
        my $sum = 0;
        $sum += GetSel4($bits, [0,0], [0,1], [3,2], [8,0]) foreach 1..17; #FUCK ME! 17, not 16!!
        GetSel4($bits, [2,0], [2,4], [4,8], [8,1]) foreach 1..$sum;
    }
    for ($i=0; $i<$numMarkers{0xda}; ++$i) {
        my $numComps = GetBits($bits, 2) + 1;
        SkipBits($bits, 20 + 6 * $numComps); # skip a bunch of crap
        GetSel4($bits, [0,0], [0,1], [0,2], [3,3]);
    }
    SkipBits($bits, 16) if $numMarkers{0xdd};
    for ($i=0; $i<$numMarkers{0xda}; ++$i) {
        my $numReset = GetSel4($bits, [0,0], [2,1], [4,4], [16,20]);
        GetSel4($bits, [0,0], [3,1], [5,9], [28,41]) foreach 1..$numReset;
        my $extraRuns = GetSel4($bits, [0,0], [2,1], [4,4], [16,20]);
        foreach (1..$extraRuns) {
            GetSel4($bits, [0,1], [2,2], [4,5], [8,20]);
            GetSel4($bits, [0,0], [3,1], [5,9], [28,41]);
        }
    }
    my $interLen = 0;
    for ($i=0; $i<$numMarkers{0xff}; ++$i) {
        $interLen += GetBits($bits, 16);
    }
    $payLen += $interLen;
    push @jbrdBitPos, $$bits{Pos};  # 1) bit position at start of tailLen
    my $tailLen = GetSel4($bits, [0,0], [8,1], [16,257], [22,65793]);
    push @jbrdBitPos, $$bits{Pos};  # 2) bit position at end of tailLen
    $payLen += $tailLen;
    SkipBits($bits, GetBits($bits,24)) if GetBits($bits,1); # skip any padding
    push @jbrdBitPos, $$bits{Pos};  # 3) bit position at end of bitstream
    my $pos = int(($$bits{Pos} + 7) / 8);
    if ($verbose > 1) {
        $et->VPrint(1, "$$et{INDENT}Num quantization tables: $numQuant\n");
        $et->VPrint(1, "$$et{INDENT}Num Huffman tables: $numHuff\n");
        $et->VPrint(1, "$$et{INDENT}Intermarker data length: $interLen\n");
        $et->VPrint(1, "$$et{INDENT}Tail data length: $tailLen\n");
        $et->VPrint(1, "$$et{INDENT}Bitstream size: $$bits{Pos} bits ($pos bytes)\n");
    }
#
# Extract data from the Brotli-compressed stream:
#   1) Unknown app markers
#   2) COM segments
#   3) intermarkers
#   4) tail data
#
    my $more = length(${$$dirInfo{DataPt}}) - $pos;
    if ($$bits{Error} or $more < 1 or $more == 1 and $payLen) {
        my $str = 'Error parsing jbrd bitstream';
        $isWriting ? $et->Error($str) : $et->Warn($str);
    }
    if ($verbose > 1) {
        $et->VPrint(1, "$$et{INDENT}Compressed 'jbrd' payload ($more bytes):\n");
        $et->VerboseDump($$dirInfo{DataPt}, Start => $pos, Base => $$dirInfo{Base});
    }
    $$jbrd{Segment} = \@jpgSeg;
    if ($isWriting) {
        # save necessary information for rewriting this box
        $$jbrd{DataPt} = $$dirInfo{DataPt};
        $$jbrd{Markers} = \@markers;
        $$jbrd{BitPos} = \@jbrdBitPos;
    }
    # all done here unless we need to uncompress any of the payload
    return 1 unless $payLen > $interLen or $isWriting and $interLen;
    # special case: no need to uncompress if no intermarkers and deleting all metadata
    return 1 if $isWriting and $$et{DEL_GROUP}{'*'} and not $interLen;

    my $dat = substr ${$$dirInfo{DataPt}}, $pos;
    BrotliUncompress($et, \$dat, 'jbrd', $payLen) or delete($$et{jbrdInfo}), return 0;
    my $len = length($dat);
    if ($verbose > 1) {
        $et->VPrint(1, "$$et{INDENT}Uncompressed 'jbrd' payload ($len bytes):\n");
        $et->VerboseDump(\$dat);
    }
    if ($len != $payLen) {
        my $str = "Incorrect jbrd payload size (found $len bytes, expected $payLen)";
        $isWriting ? $et->Error($str) : $et->Warn($str);
        return 0;
    }
    # extract necessary information from Brotli stream for later processing
    # (wait until after we have the main EXIF/XMP)
    foreach $seg (@jpgSeg) {
        next unless $$seg[0] eq '0' or $$seg[0] eq 'COM';
        # (contrary to documentation, COM segment data begins with 0xfe)
        $$seg[3] = "\xff" . substr($dat, $$seg[1], $$seg[2]);
        if ($verbose > 1) {
            my $str = $$seg[0] ? 'COM' : 'APP';
            $et->VPrint(1, sprintf("%s%s data: pos=0x%x len=%d\n",$$et{INDENT},$str,$$seg[1],$$seg[2]));
            $et->VerboseDump(\$$seg[3], Start => 1, Addr => $$seg[1]);
        }
    }
    if ($interLen and ($isWriting or $verbose > 1)) {
        my $pos = $payLen - $tailLen - $interLen;
        $$jbrd{Intermarkers} = substr($dat, $pos, $interLen);
        if ($verbose > 1) {
            $et->VPrint(1, sprintf("%sIntermarker data: pos=0x%x len=%d\n",$$et{INDENT},$pos,$interLen));
            $et->VerboseDump(\$$jbrd{Intermarkers}, Addr => $pos);
        }
    }
    if ($tailLen) {
        $$jbrd{Trailer} = substr($dat, $payLen-$tailLen, $tailLen);
        if ($verbose > 1) {
            my $pos = $payLen - $tailLen;
            $et->VPrint(1, sprintf("%sTail data: pos=0x%x len=%d\n",$$et{INDENT},$pos,$tailLen));
            $et->VerboseDump(\$$jbrd{Trailer}, Addr => $pos);
        }
    }
    return 1;
}

#------------------------------------------------------------------------------
# Extract parameters from JPEG XL codestream
# Inputs: 0) ExifTool ref, 1) dirInfo ref (with DataPt), 2) optional tag table ref
# Returns: 1 on success
sub ProcessJXLCodestream($$;$)
{
    my ($et, $dirInfo, $tagTbl) = @_;
    my $dataPt = $$dirInfo{DataPt};

    unless ($$dataPt =~ /^(\0\0\0\0)?\xff\x0a/) { # validate codestream
        return $tagTbl ? 1 : 0; # fail if it was a JXL codestream file
    }
    # ignore if already extracted (ie. subsequent jxlp boxes)
    return 1 if $$et{ProcessedJXLCodestream};
    $$et{ProcessedJXLCodestream} = 1;
    $et->VerboseDir('JXLCodestream');
    # work with first 64 bytes of codestream data
    # (and add padding if necessary to avoid unpacking past end of data)
    my $dat;
    if (length $$dataPt > 64) {
        $dat = substr($$dataPt, 0, 64);
    } elsif (length $$dataPt < 18) {
        $dat = $$dataPt . ("\0" x 18); # (so we'll have a minimum 14 bytes to work with)
    } else {
        $dat = $$dataPt;
    }
    $dat =~ s/^\0\0\0\0//s;  # remove jxlp header word
    my $bits = {
        DataPt => \$dat,
        Pos    => 16, # (start at bit 16)
    };
    my ($x, $y);
    my $small = GetBits($bits, 1);
    if ($small) {
        $y = (GetBits($bits, 5) + 1) * 8;
    } else {
        $y = GetBits($bits, [9, 13, 18, 30]->[GetBits($bits, 2)]) + 1;
    }
    my $ratio = GetBits($bits, 3);
    if ($ratio == 0) {
        if ($small) {
            $x = (GetBits($bits, 5) + 1) * 8;;
        } else {
            $x = GetBits($bits, [9, 13, 18, 30]->[GetBits($bits, 2)]) + 1;
        }
    } else {
        my $r = [[1,1],[12,10],[4,3],[3,2],[16,9],[5,4],[2,1]]->[$ratio-1];
        $x = int($y * $$r[0] / $$r[1]);
    }
    $tagTbl or $tagTbl = GetTagTable('Image::ExifTool::JXL::Main');
    $et->HandleTag($tagTbl, ImageWidth => $x);
    $et->HandleTag($tagTbl, ImageHeight => $y);
    my $orientation = 1;
    $orientation = GetBits($bits, 3) + 1 if not GetBits($bits, 1) and GetBits($bits, 1);
    $et->HandleTag($tagTbl, Orientation => $orientation);
    return 1;
}

#------------------------------------------------------------------------------
# Read/write meta information in a JPEG XL image
# Inputs: 0) ExifTool object reference, 1) dirInfo reference
# Returns: 1 on success, 0 if this wasn't a valid JPEG XL file, -1 on write error
sub ProcessJXL($$)
{
    my ($et, $dirInfo) = @_;
    my $raf = $$dirInfo{RAF};
    my $outfile = $$dirInfo{OutFile};
    my ($hdr, $buff);

    return 0 unless $raf->Read($hdr,12) == 12;
    if ($hdr eq "\0\0\0\x0cJXL \x0d\x0a\x87\x0a") {
        # JPEG XL in ISO BMFF container
        $$et{IsJXL} = 1;
    } elsif ($hdr =~ /^\xff\x0a/) {
        # JPEG XL codestream
        if ($outfile) {
            if ($$et{OPTIONS}{IgnoreMinorErrors}) {
                $et->Warn('Wrapped JXL codestream in ISO BMFF container');
            } else {
                $et->Error('Will wrap JXL codestream in ISO BMFF container for writing',1);
                return 0;
            }
            $$et{IsJXL} = 2;
            my $buff = "\0\0\0\x0cJXL \x0d\x0a\x87\x0a\0\0\0\x14ftypjxl \0\0\0\0jxl ";
            # add metadata to empty ISO BMFF container
            $$dirInfo{RAF} = File::RandomAccess->new(\$buff);
        } else {
            $et->SetFileType('JXL Codestream','image/jxl', 'jxl');
            if ($$et{ImageDataHash} and $raf->Seek(0,0)) {
                $et->ImageDataHash($raf, undef, 'JXL');
            }
            return ProcessJXLCodestream($et, { DataPt => \$hdr });
        }
    } else {
        return 0;
    }
    $raf->Seek(0,0) or $et->Error('Seek error'), return 0;

    # quickly scan ahead to first jxlc or main jxlp to see if jbrd box exists
    my $beforeImage;
    for (;;) {
        my $n = $raf->Read($buff, 8);
        last unless $n == 8;
        my $boxLen = unpack('N', $buff) - 8; # length of box payload
        my $boxID = substr($buff, 4, 4);
        $boxID eq 'jxlc' and $beforeImage = 1, last;
        if ($boxLen == -7) {
            $raf->Read($buff, 8) == 8 or last;
            my ($hi, $lo) = unpack('N2', $buff);
            $hi and $et->Warn("Can't currently handle JPEG 2000 boxes > 4 GB"), last;
            $boxLen = $lo - 16;     # length of remaining box data
        }
        last if $boxLen < 0;
        if ($boxID eq 'jbrd') {
            $$et{jbrdInfo} = { };
        } elsif ($boxID eq 'jxlp') {
            $boxLen > 1 and $raf->Read($buff, 1) or last;
            ord($buff) & 0x80 and $beforeImage = 1, last;
            $raf->Seek($boxLen - 1, 1) or last;
            next;
        }
        $raf->Seek($boxLen, 1) or last; # skip box data
    }
    # jbrd box is meaningless unless it comes before the main image
    if ($$et{jbrdInfo} and not $beforeImage) {
        $et->Warn('Out-of-place jbrd box is ignored');
        delete $$et{jbrdInfo};
    }
    $raf->Seek(0,0) or $et->Error('Seek error'), return 0;

    my $success = Image::ExifTool::Jpeg2000::ProcessJP2($et, $dirInfo);

    if ($outfile and $success > 0 and $$et{IsJXL} == 2) {
        # attach the JXL codestream box to the ISO BMFF file
        $raf->Seek(0,2) or return -1;
        my $size = $raf->Tell();
        $raf->Seek(0,0) or return -1;
        SetByteOrder('MM');
        Write($outfile, Set32u($size + 8), 'jxlc') or return -1;
        while ($raf->Read($buff, 65536)) {
            Write($outfile, $buff) or return -1;
        }
    }
    return $success;
}

1;  # end

__END__

=head1 NAME

Image::ExifTool::JXL - Read/write JPEG XL meta information

=head1 SYNOPSIS

This module is used by Image::ExifTool

=head1 DESCRIPTION

This module contains routines required by Image::ExifTool to read and write
JPEG XL files.

=head1 AUTHOR

Copyright 2003-2026, Phil Harvey (philharvey66 at gmail.com)

This library is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

=head1 REFERENCES

=over 4

=item L<https://github.com/libjxl/libjxl>

=back

=head1 SEE ALSO

L<Image::ExifTool::TagNames/JXL Tags>,
L<Image::ExifTool(3pm)|Image::ExifTool>

=cut

