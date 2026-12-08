#------------------------------------------------------------------------------
# File:         Vivo.pm
#
# Description:  Read the Vivo UUID box in MP4 videos
#
# Notes:      - sample from https://sourceforge.net/p/exiftool/discussion/dev/thread/3b1a2d35ad/
#
# Revisions:    2026-12-03 - P. Harvey Created
#------------------------------------------------------------------------------

package Image::ExifTool::Vivo;
use strict;
use vars qw($VERSION);
use Image::ExifTool qw(:DataAccess :Utils);
use Image::ExifTool::JSON;

$VERSION = '1.00';

%Image::ExifTool::Vivo::Main = (
    GROUPS => { 0 => 'JSON', 1 => 'JSON', 2 => 'Camera' },
    VARS => { NO_LOOKUP => 1, LONG_TAGS => 1 },
    PROCESS_PROC => \&Image::ExifTool::JSON::ProcessJSON,
    NOTES => "Tags seen in vivoMediaExtInfo UUID box of Android live photo MP4's.",
    'com.android.camera.takenmodel'   => 'TakenModel',
    'com.android.camera.camerafacing' => 'CameraFacing',
    'com.android.camera.imageTime'    => 'ImageTime',
    'com.android.camera.moduleid'     => 'ModuleID',
    'com.android.camera.livephoto'    => 'LivePhoto',
    'version'                         => 'VivoVersion',
    'com.android.camera.faceInfo'     => 'FaceInfo',
);

1;  # end

__END__

=head1 NAME

Image::ExifTool::Vivo - Read the Vivo UUID box in MP4 videos

=head1 SYNOPSIS

This module is used by Image::ExifTool

=head1 DESCRIPTION

This module contains definitions required by Image::ExifTool read
information the Vivo UUID box.

=head1 AUTHOR

Copyright 2003-2026, Phil Harvey (philharvey66 at gmail.com)

This library is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

=head1 SEE ALSO

L<Image::ExifTool::TagNames/Vivo Tags>,
L<Image::ExifTool(3pm)|Image::ExifTool>

=cut

