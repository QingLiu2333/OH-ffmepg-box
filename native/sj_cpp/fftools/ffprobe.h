//
// Created on 2025/11/28.
//
// Node APIs are not fully supported. To solve the compilation error of the interface cannot be found,
// please include "napi/native_api.h".

#ifndef FFMPEG_HARMONY_OS_FFPROBE_H
#define FFMPEG_HARMONY_OS_FFPROBE_H

#include "fftools/cmdutils.h"
#include "textformat/avtextformat.h"
#include <stdint.h>

#define SHOW_OPTIONAL_FIELDS_AUTO       -1
#define SHOW_OPTIONAL_FIELDS_NEVER       0
#define SHOW_OPTIONAL_FIELDS_ALWAYS      1

typedef struct ReadInterval {
    int id;             ///< identifier
    int64_t start, end; ///< start, end in second/AV_TIME_BASE units
    int has_start, has_end;
    int start_is_offset, end_is_offset;
    int duration_frames;
} ReadInterval;

typedef struct {
    CommonUserdata common;
//    const char program_name[] = "ffprobe";
//    const int program_birth_year = 2007;
//    
    int do_analyze_frames;// = 0;
    int do_bitexact;// = 0;
    int do_count_frames;// = 0;
    int do_count_packets;// = 0;
    int do_read_frames;//  = 0;
    int do_read_packets;// = 0;
    int do_show_chapters;// = 0;
    int do_show_error;//   = 0;
    int do_show_format;//  = 0;
    int do_show_frames;//  = 0;
    int do_show_packets;// = 0;
    int do_show_programs;// = 0;
    int do_show_stream_groups;// = 0;
    int do_show_stream_group_components;// = 0;
    int do_show_streams;// = 0;
    int do_show_stream_disposition;// = 0;
    int do_show_stream_group_disposition;// = 0;
    int do_show_data;//    = 0;
    int do_show_program_version;//  = 0;
    int do_show_library_versions;// = 0;
    int do_show_pixel_formats;// = 0;
    int do_show_pixel_format_flags;// = 0;
    int do_show_pixel_format_components;// = 0;
    int do_show_log;// = 0;

    int do_show_chapter_tags;// = 0;
    int do_show_format_tags;// = 0;
    int do_show_frame_tags;// = 0;
    int do_show_program_tags;// = 0;
    int do_show_stream_group_tags;// = 0;
    int do_show_stream_tags;// = 0;
    int do_show_packet_tags;// = 0;

    int show_value_unit;//              = 0;
    int use_value_prefix;//             = 0;
    int use_byte_value_binary_prefix;// = 0;
    int use_value_sexagesimal_format;// = 0;
    int show_private_data;//            = 1;

//    #define SHOW_OPTIONAL_FIELDS_AUTO       -1
//    #define SHOW_OPTIONAL_FIELDS_NEVER       0
//    #define SHOW_OPTIONAL_FIELDS_ALWAYS      1
    int show_optional_fields;// = SHOW_OPTIONAL_FIELDS_AUTO;

    char *output_format;
    char *stream_specifier;
    char *show_data_hash;
    
    ReadInterval *read_intervals;
    int read_intervals_nb;// = 0;
    
    int find_stream_info;//  = 1;
    
    OptionDef *options;// NULL
    
    
    /* FFprobe context */
    const char *input_filename;
    const char *print_input_filename;
    const AVInputFormat *iformat;// = NULL;
    const char *output_filename;// = NULL;
    
    int nb_streams;
    uint64_t *nb_streams_packets;
    uint64_t *nb_streams_frames;
    int *selected_streams;
    int *streams_with_closed_captions;
    int *streams_with_film_grain;
    
    AVTextFormatSection *sections;// NULL;
    size_t nb_sections;
    
    AVIOInterruptCB int_cb;
} FFprobeUserdata;

extern void ctx_init_ffprobe(const char *name);
extern FFprobeUserdata *ctx_get_ffprobe_userdata(void);
extern void ffprobe_init_userdata(FFprobeUserdata *userdata);
extern OptionDef* ffprobe_create_options_priv(FFprobeUserdata *userdata);
extern void ffprobe_show_help_default(const char *opt, const char *arg);
#endif //FFMPEG_HARMONY_OS_FFPROBE_H
