#------------------------------------------------------------------------------
# File:         Hasselblad.pm
#
# Description:  Hasselblad EXIF maker notes tags
#
# Revisions:    2026-12-11 - P. Harvey Created
#
# References:   1) https://github.com/FocusPointsLrC/Focus-Points/issues/315
#               2) forum13336
#               3) https://www.fotosidan.se/forum/threads/kameratillverkarnas-on%C3%B6diga-hemlighetsmakeri.179211
#               IB) Iliah Borg private communication (LibRaw)
#------------------------------------------------------------------------------

package Image::ExifTool::Hasselblad;

use strict;
use vars qw($VERSION);
use Image::ExifTool::Exif;

$VERSION = '1.00';

# older Hasselblad maker notes (ref PH)
%Image::ExifTool::Hasselblad::Main = (
    WRITE_PROC => \&Image::ExifTool::Exif::WriteExif,
    CHECK_PROC => \&Image::ExifTool::Exif::CheckExif,
    GROUPS => { 0 => 'MakerNotes', 2 => 'Camera' },
    NOTES => q{
        Tags extracted from the maker notes of Hasselblad cameras.  Relatively few
        tags are currently known.  Use the Unknown (-u) option to see all of the
        unknown information, and please report back if you discover what any of it
        means.
    },
    0x0005 => { #2
        Name => 'WhiteBalance',
        Writable => 'int32u',
        ValueConv => '$val & 0xff', # sometimes upper bits are 0xa000, don't know why
        PrintConv => {
            1 => 'Auto',
            2 => 'Daylight',
            3 => 'Tungsten',
            4 => 'Fluorescent',
            5 => 'Flash',
            6 => 'Manual',
            10 => 'Cloudy',
            11 => 'Shade',
        },
    },
    # 0x0007 int32s - seen: 0,32767
    # 0x0008 int32s - seen: 0
    # 0x000f int32u[7]
    0x0011 => { Name => 'SensorCode', Writable => 'int32u' }, #IB/3
    0x0012 => { #IB
        Name => 'HasselbladModelID',
        Writable => 'int32u',
        PrintConv => {
            15 => 'Ixpress CF132',
            18 => 'H2D',
            19 => 'CFV',
            22 => 'H3D-39 II',
            25 => 'CFV-39',
            28 => 'H3D',
            50 => 'H5D',
            53 => 'CFV-50c',
            60 => 'H6D',
            61 => 'H6D-100cMS',
            64 => 'X1D',
            66 => 'X1D II 50C',
            68 => 'CFV II 50C',
            69 => 'X2D 100C',
            70 => 'CFV 100C',
            71 => 'X2D II 100C', #github
        },
    },
    # 0x0013 int32u[1 or 2]: often see values 1534,7168,8192
    # 0x0014 int32u - seen: 1,2 (ApprovalStatus? ref 3)
    0x0015 => { Name => 'HasselbladModel', Writable => 'string' },
    0x0016 => { Name => 'CoatingCode', Writable => 'int32u' }, #IB/3
    0x0017 => { #1
        Name => 'FocusInfo',
        SubDirectory => { TagTable => 'Image::ExifTool::Hasselblad::FocusInfo' },
    },
    # 0x0018 undef[17]
    # 0x0019 undef[512] - starts with the string "GAIN"
    # 0x001a undef[291840]
    # 0x001b int16u[2] - seen: "19 7680","22 4192"
    # 0x001e int32u - seen: 16 (aperture-related? ref 3)
    # 0x0020 int32u - seen: 3,6,7,17,20,21
    # 0x0022 int32u - seen: 2,6
    # 0x0023 rational64u - seen: 1.0-1.454
    # 0x0025 int32u - seen: 2,3,4
    # 0x0026 int16u[2] - seen: "8192 1"
    0x0028 => { Name => 'PhocusSoftwareVersion', Writable => 'string' }, # eg. "Phocus 3.6.2 64 bit PC"
    # 0x0029 rational64u[N] - seen: only zeros
    # 0x002a rational64s[12] - seen: "1 1 1 then numbers from -.5 to .5
    # 0x002c int32u[5] - seen: "0 0 0 0"
    # 0x002d int32u[10] - seen: 8 0's then "100 0","100 6","-1 100"
    # 0x002f rational32s[2] - seen: "7 0","-5 198"
    # 0x0030 int16u[2] - seen: "0 0"
    # 0x0031 int16u[2] - seen: "0 0","4080 5440","7216 5412"
    # 0x0032 undef[256] - seen "ng extreme pixels (bla" in middle of block
    # 0x0033 undef[17] - seen mostly zeros
    # 0x0034 rational64s[51] - seen: "25 -1 0 0 0 -1..."
    # 0x0036 rational64s[12]
    # 0x003a int32u[6] - seen: zeros
    # 0x0040 rational64s - seen: 3.39-17.43
    # 0x0042 undef[1024] or int16u[1536]
    # 0x0045 int32s - seen: 64,100 (differs from EXIF:ISO) (resolution-related? ref 3)
    # 0x0046 rational64u - seen: 1,1.005,4,6.273,25.079
    0x0047 => { #1
        Name => 'AFBox',
        Writable => 'int16u',
        Count => 7,
        Notes => 'coordinates normalized to the range 0-10000',
        PrintConv => '$val =~ s/^(\d+) (\d+) (\d+) (\d+) (\d+) (\d+) (\d+)$/Count=$1 Center=$2,$3 Size=$4,$5 Unknown=$6,$7/; $val',
        PrintConvInv => 'my @a=$val=~/\d+/g; "@a"',
    },
    0x004a => { #2
        Name => 'ShutterMode',
        Writable => 'int16u',
        PrintConv => { 0 => 'Mechanical', 1 => 'Electronic' },
    },
    0x004b => { #1
        Name => 'AFDiag',
        SubDirectory => { TagTable => 'Image::ExifTool::Hasselblad::AFDiag' },
    },
    # 0x0059 int16u[5]
    # 0x005a undef[4096]
    0x005b => { #2
        Name => 'DriveMode',
        Writable => 'int32s',
        PrintConv => {
            0 => 'Single Shot',
            1 => 'Continuous',
            2 => 'Self-timer',
            3 => 'Interval',
            4 => 'Exposure Bracketing',
            5 => 'Focus Bracketing',
        },
    },
    # 0x005c int32s - seen: 0,1
    # 0x005d int32s - seen: 0
    # 0x005e int32s - seen: 0
    # 0x005f int32s - seen: 0,1
    0x0060 => { Name => 'UnknownID', Writable => 'string' }, # eg. "3ETDKBNR012URP","5EGZJAV004001V"
    0x0061 => { Name => 'SerialNumber', Writable => 'string' }, #(NC) eg. "8OHH10372","8PHP10464"
    # ^- 2 digit model type, 2 digit year using "VHPICTURES"=>"1234567890" mapping, 5-digit sequence
    # 0x0062 undef[78]
    # 0x0063 rational64u - seen 0x003-0x007,undef
    0x0079 => { #1
        Name => 'SubjectInfo',
        SubDirectory => { TagTable => 'Image::ExifTool::Hasselblad::SubjectInfo'},
    },
    # 0xc628 - white-balance related? (ref 3)
);

# focus information (ref 1)
%Image::ExifTool::Hasselblad::FocusInfo = (
    PROCESS_PROC => \&Image::ExifTool::ProcessBinaryData,
    WRITE_PROC => \&Image::ExifTool::WriteBinaryData,
    CHECK_PROC => \&Image::ExifTool::CheckBinaryData,
    WRITABLE => 1,
    FIRST_ENTRY => 0,
    GROUPS => { 0 => 'MakerNotes', 2 => 'Camera' },
    0 => {
        Name => 'FocusMode',
        PrintConv => {
            0x02 => 'MF',
            0x42 => 'AF-S',
            0x82 => 'AF-C',
        },
    },
    5 => { Name => 'FocusDetectionFlag', Unknown => 1 },
);

%Image::ExifTool::Hasselblad::AFDiag = (
    PROCESS_PROC => \&Image::ExifTool::ProcessBinaryData,
    WRITE_PROC => \&Image::ExifTool::WriteBinaryData,
    CHECK_PROC => \&Image::ExifTool::CheckBinaryData,
    WRITABLE => 1,
    FIRST_ENTRY => 0,
    GROUPS => { 0 => 'MakerNotes', 2 => 'Camera' },
    0 => { #2
        Name => 'FocusMode2',
        Format => 'undef[50]',
        Writable => 0,
        RawConv => q{
            return 0 if $val =~ /^AF_DEBUG_INFO: no valid AF debug info, maybe MF/;
            return 1 if $val =~ /^AF_DEBUG_INFO: focus point/;
            return undef
        },
        PrintConv => { 0 => 'MF', 1 => 'AF' },
    },
    805 => { #1
        Name => 'FocusPointMode',
        Condition => '$$self{Model} =~ /X2D II\b/',
        Notes => 'X2D II only',
        PrintConv => {
            0 => 'Spot',
            2 => 'Wide',
            3 => 'Expanded Spot',
            5 => 'Custom',
        },
    },
);

%Image::ExifTool::Hasselblad::SubjectInfo = (
    PROCESS_PROC => \&Image::ExifTool::ProcessBinaryData,
    WRITE_PROC => \&Image::ExifTool::WriteBinaryData,
    CHECK_PROC => \&Image::ExifTool::CheckBinaryData,
    WRITABLE => 1,
    FIRST_ENTRY => 0,
    GROUPS => { 0 => 'MakerNotes', 2 => 'Image' },
    0 => {
        Name => 'SubjectsDetected',
        Condition => '$$self{Model} =~ /X2D II\b/',
        Notes => 'X2D II only',
        PrintConv => {
            0 => 'Single Subject',
            1 => 'Multiple Subjects',
        },
    },
);

1;  # end

__END__

=head1 NAME

Image::ExifTool::Hasselblad - Hasselblad EXIF maker notes tags

=head1 SYNOPSIS

This module is loaded automatically by Image::ExifTool when required.

=head1 DESCRIPTION

This module contains definitions required by Image::ExifTool to interpret
Hasselblad maker notes in EXIF information.

=head1 AUTHOR

Copyright 2003-2026, Phil Harvey (philharvey66 at gmail.com)

This library is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

=head1 REFERENCES

=over 4

=item L<https://github.com/FocusPointsLrC/Focus-Points/issues/315>

=back

=head1 ACKNOWLEDGEMENTS

Thanks to Joachim Loehr for adding support for the type 2 maker notes, and
Jens Duttke and Robert Chi for decoding some tags.

=head1 SEE ALSO

L<Image::ExifTool::TagNames/Hasselblad Tags>,
L<Image::ExifTool(3pm)|Image::ExifTool>

=cut
