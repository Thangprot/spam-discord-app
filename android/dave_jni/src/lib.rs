use std::slice;

use dave_ffi::{
    DaveByteBuffer, DaveOpusEncoderHandle, DaveSessionHandle, DaveWebRtcHandle, dave_buffer_free,
    dave_h264_rewrite_sps_vui, dave_max_protocol_version, dave_opus_encoder_encode_float,
    dave_opus_encoder_free, dave_opus_encoder_new, dave_session_can_encrypt,
    dave_session_create_key_package, dave_session_encrypt_opus, dave_session_encrypt_video_h264,
    dave_session_execute_transition, dave_session_free, dave_session_is_ready, dave_session_new,
    dave_session_prepare_transition, dave_session_process_commit, dave_session_process_proposals,
    dave_session_process_welcome, dave_session_reinit, dave_session_reset,
    dave_session_set_external_sender, dave_session_set_passthrough_mode, dave_webrtc_free,
    dave_webrtc_get_offer_sdp, dave_webrtc_is_connected, dave_webrtc_new, dave_webrtc_send_h264,
    dave_webrtc_send_opus, dave_webrtc_set_discord_answer, dave_webrtc_take_keyframe_request,
    dave_webrtc_tx_video_packets, dave_xchacha20_poly1305_encrypt,
};
use jni::JNIEnv;
use jni::objects::{JByteArray, JClass, JFloatArray, JLongArray, JString};
use jni::sys::{jboolean, jbyteArray, jdouble, jint, jlong, jstring, JNI_FALSE, JNI_TRUE};

fn byte_buffer_to_jbytearray(env: &JNIEnv, buf: DaveByteBuffer) -> jbyteArray {
    if buf.ptr.is_null() || buf.len == 0 {
        unsafe { dave_buffer_free(buf) };
        return std::ptr::null_mut();
    }
    let slice_bytes = unsafe { slice::from_raw_parts(buf.ptr, buf.len) };
    let out = env
        .byte_array_from_slice(slice_bytes)
        .map(|arr| arr.into_raw())
        .unwrap_or(std::ptr::null_mut());
    unsafe { dave_buffer_free(buf) };
    out
}

fn to_jbool(v: bool) -> jboolean {
    if v { JNI_TRUE } else { JNI_FALSE }
}

// ============================================================================
// DAVE E2EE SESSION JNI BINDINGS
// ============================================================================

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_maxProtocolVersion(
    _env: JNIEnv,
    _cls: JClass,
) -> jint {
    dave_max_protocol_version() as jint
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionNew(
    _env: JNIEnv,
    _cls: JClass,
    protocol_version: jint,
    user_id: jlong,
    channel_id: jlong,
) -> jlong {
    let ptr = dave_session_new(protocol_version as u16, user_id as u64, channel_id as u64);
    ptr as usize as jlong
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionFree(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) {
    if handle != 0 {
        unsafe { dave_session_free(handle as usize as *mut DaveSessionHandle) };
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionReinit(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    protocol_version: jint,
    user_id: jlong,
    channel_id: jlong,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    to_jbool(unsafe {
        dave_session_reinit(
            handle as usize as *mut DaveSessionHandle,
            protocol_version as u16,
            user_id as u64,
            channel_id as u64,
        )
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionReset(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    to_jbool(unsafe { dave_session_reset(handle as usize as *mut DaveSessionHandle) })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionIsReady(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    to_jbool(unsafe { dave_session_is_ready(handle as usize as *const DaveSessionHandle) })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionCanEncrypt(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    to_jbool(unsafe { dave_session_can_encrypt(handle as usize as *const DaveSessionHandle) })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionCreateKeyPackage(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) -> jbyteArray {
    if handle == 0 {
        return std::ptr::null_mut();
    }
    let buf = unsafe { dave_session_create_key_package(handle as usize as *mut DaveSessionHandle) };
    byte_buffer_to_jbytearray(&env, buf)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionSetExternalSender(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    data: JByteArray,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    let Ok(bytes) = env.convert_byte_array(data) else {
        return JNI_FALSE;
    };
    to_jbool(unsafe {
        dave_session_set_external_sender(
            handle as usize as *mut DaveSessionHandle,
            bytes.as_ptr(),
            bytes.len(),
        )
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionProcessProposals(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    op_type: jint,
    proposals: JByteArray,
    expected_user_ids: JLongArray,
) -> jbyteArray {
    if handle == 0 {
        return std::ptr::null_mut();
    }
    let Ok(prop_bytes) = env.convert_byte_array(proposals) else {
        return std::ptr::null_mut();
    };
    let uids: Vec<u64> = if expected_user_ids.is_null() {
        Vec::new()
    } else if let Ok(len) = env.get_array_length(&expected_user_ids) {
        let mut tmp = vec![0i64; len.max(0) as usize];
        if env.get_long_array_region(&expected_user_ids, 0, &mut tmp).is_ok() {
            tmp.into_iter().map(|v| v as u64).collect()
        } else {
            Vec::new()
        }
    } else {
        Vec::new()
    };

    let mut out_buf = DaveByteBuffer {
        ptr: std::ptr::null_mut(),
        len: 0,
        cap: 0,
    };
    let ok = unsafe {
        dave_session_process_proposals(
            handle as usize as *mut DaveSessionHandle,
            op_type as u8,
            prop_bytes.as_ptr(),
            prop_bytes.len(),
            if uids.is_empty() { std::ptr::null() } else { uids.as_ptr() },
            uids.len(),
            &mut out_buf,
        )
    };
    if !ok {
        unsafe { dave_buffer_free(out_buf) };
        return std::ptr::null_mut();
    }
    byte_buffer_to_jbytearray(&env, out_buf)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionProcessCommit(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    commit: JByteArray,
) -> jint {
    if handle == 0 {
        return -1;
    }
    let Ok(bytes) = env.convert_byte_array(commit) else {
        return -1;
    };
    unsafe {
        dave_session_process_commit(
            handle as usize as *mut DaveSessionHandle,
            bytes.as_ptr(),
            bytes.len(),
        ) as jint
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionProcessWelcome(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    welcome: JByteArray,
    recognized_user_ids: JLongArray,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    let Ok(bytes) = env.convert_byte_array(welcome) else {
        return JNI_FALSE;
    };
    let uids: Vec<u64> = if recognized_user_ids.is_null() {
        Vec::new()
    } else if let Ok(len) = env.get_array_length(&recognized_user_ids) {
        let mut tmp = vec![0i64; len.max(0) as usize];
        if env.get_long_array_region(&recognized_user_ids, 0, &mut tmp).is_ok() {
            tmp.into_iter().map(|v| v as u64).collect()
        } else {
            Vec::new()
        }
    } else {
        Vec::new()
    };
    to_jbool(unsafe {
        dave_session_process_welcome(
            handle as usize as *mut DaveSessionHandle,
            bytes.as_ptr(),
            bytes.len(),
            if uids.is_empty() { std::ptr::null() } else { uids.as_ptr() },
            uids.len(),
        )
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionPrepareTransition(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    transition_id: jint,
    protocol_version: jint,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    to_jbool(unsafe {
        dave_session_prepare_transition(
            handle as usize as *mut DaveSessionHandle,
            transition_id as u16,
            protocol_version as u16,
        )
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionExecuteTransition(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    transition_id: jint,
) -> jint {
    if handle == 0 {
        return 0;
    }
    unsafe { dave_session_execute_transition(handle as usize as *mut DaveSessionHandle, transition_id as u16) as jint }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionSetPassthroughMode(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    passthrough: jboolean,
    transition_expiry: jint,
) {
    if handle != 0 {
        unsafe {
            dave_session_set_passthrough_mode(
                handle as usize as *mut DaveSessionHandle,
                passthrough != JNI_FALSE,
                transition_expiry.max(0) as u32,
            )
        };
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionEncryptOpus(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    opus_data: JByteArray,
) -> jbyteArray {
    if handle == 0 {
        return std::ptr::null_mut();
    }
    let Ok(bytes) = env.convert_byte_array(opus_data) else {
        return std::ptr::null_mut();
    };
    let buf = unsafe {
        dave_session_encrypt_opus(handle as usize as *mut DaveSessionHandle, bytes.as_ptr(), bytes.len())
    };
    byte_buffer_to_jbytearray(&env, buf)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_sessionEncryptVideoH264(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    annexb_data: JByteArray,
) -> jbyteArray {
    if handle == 0 {
        return std::ptr::null_mut();
    }
    let Ok(bytes) = env.convert_byte_array(annexb_data) else {
        return std::ptr::null_mut();
    };
    let buf = unsafe {
        dave_session_encrypt_video_h264(
            handle as usize as *mut DaveSessionHandle,
            bytes.as_ptr(),
            bytes.len(),
        )
    };
    byte_buffer_to_jbytearray(&env, buf)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_h264RewriteSpsVui(
    env: JNIEnv,
    _cls: JClass,
    sps_nalu: JByteArray,
) -> jbyteArray {
    let Ok(bytes) = env.convert_byte_array(sps_nalu) else {
        return std::ptr::null_mut();
    };
    let buf = unsafe { dave_h264_rewrite_sps_vui(bytes.as_ptr(), bytes.len()) };
    byte_buffer_to_jbytearray(&env, buf)
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_xchacha20Poly1305Encrypt(
    env: JNIEnv,
    _cls: JClass,
    key: JByteArray,
    nonce24: JByteArray,
    aad: JByteArray,
    plaintext: JByteArray,
) -> jbyteArray {
    let Ok(key_b) = env.convert_byte_array(key) else {
        return std::ptr::null_mut();
    };
    let Ok(nonce_b) = env.convert_byte_array(nonce24) else {
        return std::ptr::null_mut();
    };
    let Ok(aad_b) = env.convert_byte_array(aad) else {
        return std::ptr::null_mut();
    };
    let Ok(pt_b) = env.convert_byte_array(plaintext) else {
        return std::ptr::null_mut();
    };
    if key_b.len() != 32 || nonce_b.len() != 24 {
        return std::ptr::null_mut();
    }
    let buf = unsafe {
        dave_xchacha20_poly1305_encrypt(
            key_b.as_ptr(),
            nonce_b.as_ptr(),
            aad_b.as_ptr(),
            aad_b.len(),
            pt_b.as_ptr(),
            pt_b.len(),
        )
    };
    byte_buffer_to_jbytearray(&env, buf)
}

// ============================================================================
// OPUS 256KBPS ENCODER JNI BINDINGS
// ============================================================================

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_opusEncoderNew(
    _env: JNIEnv,
    _cls: JClass,
    sample_rate: jint,
    channels: jint,
    bitrate: jint,
) -> jlong {
    dave_opus_encoder_new(sample_rate, channels, bitrate) as usize as jlong
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_opusEncoderFree(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) {
    if handle != 0 {
        unsafe { dave_opus_encoder_free(handle as usize as *mut DaveOpusEncoderHandle) };
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_opusEncoderEncodeFloat(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    left: JFloatArray,
    right: JFloatArray,
) -> jbyteArray {
    if handle == 0 {
        return std::ptr::null_mut();
    }
    let Ok(l_len) = env.get_array_length(&left) else {
        return std::ptr::null_mut();
    };
    let Ok(r_len) = env.get_array_length(&right) else {
        return std::ptr::null_mut();
    };
    let n = l_len.min(r_len).max(0) as usize;
    if n == 0 {
        return std::ptr::null_mut();
    }
    let mut l_buf = vec![0.0f32; n];
    let mut r_buf = vec![0.0f32; n];
    if env.get_float_array_region(&left, 0, &mut l_buf).is_err() {
        return std::ptr::null_mut();
    }
    if env.get_float_array_region(&right, 0, &mut r_buf).is_err() {
        return std::ptr::null_mut();
    }
    let out = unsafe {
        dave_opus_encoder_encode_float(
            handle as usize as *mut DaveOpusEncoderHandle,
            l_buf.as_ptr(),
            r_buf.as_ptr(),
            n,
        )
    };
    byte_buffer_to_jbytearray(&env, out)
}

// ============================================================================
// WEBRTC (STR0M ICE + DTLS-SRTP) JNI BINDINGS FOR FAKE CAM & GO LIVE
// ============================================================================

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcNew(
    _env: JNIEnv,
    _cls: JClass,
    audio_ssrc: jint,
    video_ssrc: jint,
    rtx_ssrc: jint,
) -> jlong {
    dave_webrtc_new(audio_ssrc as u32, video_ssrc as u32, rtx_ssrc as u32) as usize as jlong
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcFree(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) {
    if handle != 0 {
        unsafe { dave_webrtc_free(handle as usize as *mut DaveWebRtcHandle) };
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcGetOfferSdp(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) -> jstring {
    if handle == 0 {
        return std::ptr::null_mut();
    }
    let buf = unsafe { dave_webrtc_get_offer_sdp(handle as usize as *const DaveWebRtcHandle) };
    if buf.ptr.is_null() || buf.len == 0 {
        unsafe { dave_buffer_free(buf) };
        return std::ptr::null_mut();
    }
    let slice_bytes = unsafe { slice::from_raw_parts(buf.ptr, buf.len) };
    let text = String::from_utf8_lossy(slice_bytes).into_owned();
    unsafe { dave_buffer_free(buf) };
    env.new_string(text)
        .map(|s| s.into_raw())
        .unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcSetDiscordAnswer(
    mut env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    sdp: JString,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    let Ok(s) = env.get_string(&sdp) else {
        return JNI_FALSE;
    };
    let bytes = s.to_bytes();
    to_jbool(unsafe {
        dave_webrtc_set_discord_answer(handle as usize as *mut DaveWebRtcHandle, bytes.as_ptr(), bytes.len())
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcIsConnected(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    to_jbool(unsafe { dave_webrtc_is_connected(handle as usize as *const DaveWebRtcHandle) })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcTakeKeyframeRequest(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    to_jbool(unsafe { dave_webrtc_take_keyframe_request(handle as usize as *mut DaveWebRtcHandle) })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcTxVideoPackets(
    _env: JNIEnv,
    _cls: JClass,
    handle: jlong,
) -> jlong {
    if handle == 0 {
        return 0;
    }
    unsafe { dave_webrtc_tx_video_packets(handle as usize as *const DaveWebRtcHandle) as jlong }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcSendOpus(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    opus_data: JByteArray,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    let Ok(bytes) = env.convert_byte_array(opus_data) else {
        return JNI_FALSE;
    };
    to_jbool(unsafe {
        dave_webrtc_send_opus(handle as usize as *mut DaveWebRtcHandle, bytes.as_ptr(), bytes.len())
    })
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_com_quocthang_discord_nativebridge_DaveNative_webrtcSendH264(
    env: JNIEnv,
    _cls: JClass,
    handle: jlong,
    annexb_data: JByteArray,
    frametime_ms: jdouble,
) -> jboolean {
    if handle == 0 {
        return JNI_FALSE;
    }
    let Ok(bytes) = env.convert_byte_array(annexb_data) else {
        return JNI_FALSE;
    };
    to_jbool(unsafe {
        dave_webrtc_send_h264(
            handle as usize as *mut DaveWebRtcHandle,
            bytes.as_ptr(),
            bytes.len(),
            frametime_ms,
        )
    })
}
