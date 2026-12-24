import Foundation

/// Holds the H.264 headers in ffmpeg's `trace_headers` output against what the
/// player's decoders take. ffprobe alone cannot answer this: a file can say
/// "Baseline, level 3.0" and still use slice groups or ask for two references
/// a picture, and the player refuses it.
///
/// The limits follow PodBox (`video_format.c`, and the iPod Classic's decoder
/// for what a slice may ask).
struct H264HeaderCheck {
    /// Slices one picture may have on the iPod Classic.
    static let maximumSlices = 10

    private var firstProblem: String?
    private var sawSequence = false
    private var sawPicture = false
    private var slices = 0
    private var slicesInPacket = 0

    /// Traces `frames` pictures from `start` seconds on (from the keyframe before it).
    static func arguments(for url: URL, stream: Int, start: Double, frames: Int) -> [String] {
        ["-hide_banner", "-nostdin", "-nostats"]
            + (start > 0 ? ["-ss", String(format: "%.3f", start)] : [])
            + ["-i", url.path, "-map", "0:\(stream)", "-c", "copy", "-bsf:v", "trace_headers",
               "-frames:v", "\(frames)", "-f", "null", "-"]
    }

    /// The first rule the trace breaks, in words; nil when every header passes.
    /// A trace with no headers is a problem too: nothing was proven.
    static func problem(inTrace trace: String) -> String? {
        var check = H264HeaderCheck()
        for line in trace.split(whereSeparator: \.isNewline) where check.firstProblem == nil {
            check.read(line)
        }
        if let problem = check.firstProblem { return problem }
        return check.sawSequence && check.sawPicture && check.slices > 0 ? nil : "Its H.264 headers could not be read"
    }

    /// "[trace_headers @ 0x..] 13    num_ref_idx_l0_default_active_minus1    1 = 0",
    /// or a section's name in place of the bit position.
    private mutating func read(_ line: Substring) {
        guard line.hasPrefix("[trace_headers"), let bracket = line.firstIndex(of: "]") else { return }
        let text = line[line.index(after: bracket)...].drop { $0 == " " }
        guard text.first?.isNumber == true else { return beginSection(text) }
        let parts = text.split(separator: " ")
        guard parts.count >= 4, parts[parts.count - 2] == "=", let value = Int(parts[parts.count - 1]) else { return }
        firstProblem = Self.problem(field: parts[1], value: value)
    }

    private mutating func beginSection(_ text: Substring) {
        if text.hasPrefix("Sequence Parameter Set") {
            sawSequence = true
        } else if text.hasPrefix("Picture Parameter Set") {
            sawPicture = true
        } else if text.hasPrefix("Packet:") {
            slicesInPacket = 0
        } else if text.hasPrefix("Slice Header") {
            slices += 1
            slicesInPacket += 1
            if slicesInPacket > Self.maximumSlices { firstProblem = "Its pictures are cut into too many slices" }
        }
    }

    private static func problem(field: Substring, value: Int) -> String? {
        let baseline = "Its picture is not H.264 Baseline"
        let references = "Its pictures refer to more than one other picture"
        let unsupported = "Its H.264 stream uses features the player does not have"
        switch field {
        case "profile_idc": return value == 66 ? nil : baseline
        case "level_idc": return value <= PodBoxVideoRules.maximumLevel ? nil : "Its H.264 level is above 3.0"
        case "max_num_ref_frames": return value <= 1 ? nil : references
        case "log2_max_frame_num_minus4", "log2_max_pic_order_cnt_lsb_minus4": return value <= 12 ? nil : unsupported
        case "pic_order_cnt_type": return value == 0 || value == 2 ? nil : unsupported
        case "frame_mbs_only_flag": return value == 1 ? nil : "Its picture is interlaced"
        case "pic_width_in_mbs_minus1": return value < PodBoxVideoRules.maximumWidth / 16 ? nil : PodBoxVideoRules.tooLarge
        case "pic_height_in_map_units_minus1":
            return value < PodBoxVideoRules.maximumHeight / 16 ? nil : PodBoxVideoRules.tooLarge
        case "entropy_coding_mode_flag": return value == 0 ? nil : baseline
        case "gaps_in_frame_num_allowed_flag", "num_slice_groups_minus1", "redundant_pic_cnt_present_flag",
             "weighted_pred_flag", "weighted_bipred_idc":
            return value == 0 ? nil : unsupported
        case "pic_init_qp_minus26": return (-26...25).contains(value) ? nil : unsupported
        case "chroma_qp_index_offset": return (-12...12).contains(value) ? nil : unsupported
        // In the picture parameter set, and again in a slice that overrides it.
        case "num_ref_idx_l0_default_active_minus1", "num_ref_idx_l0_active_minus1": return value == 0 ? nil : references
        case "ref_pic_list_modification_flag_l0", "adaptive_ref_pic_marking_mode_flag":
            return value == 0 ? nil : unsupported
        // P is 0 or 5, I is 2 or 7.
        case "slice_type": return [0, 2, 5, 7].contains(value) ? nil : baseline
        default: return nil
        }
    }
}
