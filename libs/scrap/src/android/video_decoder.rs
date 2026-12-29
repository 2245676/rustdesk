use super::{APPLICATION_CONTEXT, JVM};
use crate::{codec::enable_hwcodec_option, Android420ToARGB, ImageFormat, ImageRgb};
use base::message_proto::video_frame;
use hbb_common::{anyhow::anyhow, bail, bytes::Bytes, ResultType};
use jni::{
    errors::Result as JniResult,
    objects::{GlobalRef, JByteBuffer, JObject, JValue},
    sys::jboolean,
    JNIEnv,
};

const LOG_INTERVAL: std::time::Duration = std::time::Duration::from_secs(30);

pub enum FrameOutput {
    Software,
    Hardware,
    Waiting,
}

#[derive(Default)]
pub struct AndroidVideoDecoder(State);

#[derive(Default)]
enum State {
    #[default]
    Cold,
    Prime(bool, Bytes),
    Active(Codec),
    WaitingKey,
    Software,
}

impl AndroidVideoDecoder {
    pub fn decode(
        &mut self,
        frame: &video_frame::Union,
        rgb: &mut ImageRgb,
    ) -> ResultType<FrameOutput> {
        let (hevc, frames) = match frame {
            video_frame::Union::H264s(f) => (false, &f.frames),
            video_frame::Union::H265s(f) => (true, &f.frames),
            _ => return Ok(FrameOutput::Software),
        };
        let key = frames.first().is_some_and(|f| f.key);
        match &self.0 {
            State::Cold if key => {
                self.0 = if frames.len() == 1
                    && matches!(rgb.fmt, ImageFormat::ARGB)
                    && rgb.align == 1
                    && enable_hwcodec_option()
                {
                    State::Prime(hevc, frames[0].data.clone())
                } else {
                    State::Software
                };
            }
            State::Active(codec) => {
                if frames.is_empty() {
                    return Ok(FrameOutput::Waiting);
                }
                rgb.raw.resize(codec.bytes, 0);
                if frames.iter().all(|f| codec.decode(&f.data, Some(&mut rgb.raw))) {
                    return Ok(FrameOutput::Hardware);
                }
                // The software decoder hasn't seen the intervening reference frames.
                // Err asks the existing video loop for an IDR exactly once.
                if !key {
                    self.0 = State::WaitingKey;
                    bail!("Android hardware decode stopped, requesting a software keyframe");
                }
                self.0 = State::Software;
            }
            State::WaitingKey if !key => return Ok(FrameOutput::Waiting),
            State::WaitingKey | State::Prime(..) => self.0 = State::Software,
            _ => {}
        }
        Ok(FrameOutput::Software)
    }

    pub fn active(&self) -> bool {
        matches!(self.0, State::Active(_))
    }

    // The stream has no dimensions in its envelope. Publish the software keyframe
    // first, then prime MediaCodec with that same packet and its decoded size.
    pub fn after_delivery(&mut self, width: usize, height: usize) {
        if let State::Prime(hevc, data) = &self.0 {
            self.0 = match Codec::open(*hevc, width, height) {
                Ok(Some(codec)) if codec.decode(data, None) => State::Active(codec),
                Ok(_) => State::Software,
                Err(e) => {
                    hbb_common::throttled_log!(LOG_INTERVAL, warn, "Android decoder unavailable: {e}");
                    State::Software
                }
            };
        }
    }
}

struct Codec {
    object: GlobalRef,
    bytes: usize,
}

fn with_env<T>(call: impl FnOnce(&mut JNIEnv<'_>) -> JniResult<T>) -> ResultType<T> {
    let guard = JVM.read().unwrap();
    let jvm = guard.as_ref().ok_or_else(|| anyhow!("Android VM unavailable"))?;
    let mut env = jvm.attach_current_thread_as_daemon()?;
    let result = env.with_local_frame(12, call);
    if result.is_err() && env.exception_check()? {
        env.exception_clear()?;
    }
    Ok(result?)
}

impl Codec {
    fn open(hevc: bool, width: usize, height: usize) -> ResultType<Option<Self>> {
        if !(2..=8192).contains(&width) || !(2..=8192).contains(&height)
            || width * height > 4096 * 2304 || width % 2 != 0 || height % 2 != 0
        {
            return Ok(None);
        }
        let context = APPLICATION_CONTEXT.read().unwrap().clone()
            .ok_or_else(|| anyhow!("Android application unavailable"))?;
        with_env(|env| {
            let obj = env.call_method(
                &context,
                "rustCreateVideoDecoder",
                "(ZII)Ljava/lang/Object;",
                &[JValue::Bool(hevc.into()), JValue::Int(width as i32), JValue::Int(height as i32)],
            )?.l()?;
            if obj.is_null() {
                return Ok(None);
            }
            Ok(Some(Self {
                object: env.new_global_ref(obj)?,
                bytes: width * height * 4,
            }))
        })
    }

    fn decode(&self, data: &[u8], dst: Option<&mut [u8]>) -> bool {
        if data.is_empty() || data.len() > 16 * 1024 * 1024 {
            return false;
        }
        let result = with_env(|env| {
            let input = env.byte_array_from_slice(data)?;
            // Kotlin uses this buffer only inside the synchronous decode call.
            // No JNI reference or native address escapes the borrow.
            let output = match dst {
                Some(buf) => JObject::from(unsafe {
                    env.new_direct_byte_buffer(buf.as_mut_ptr(), buf.len())?
                }),
                None => JObject::null(),
            };
            env.call_method(
                &self.object,
                "decode",
                "([BLjava/nio/ByteBuffer;)Z",
                &[JValue::Object(&input), JValue::Object(&output)],
            )?.z()
        });
        match result {
            Ok(decoded) => decoded,
            Err(e) => {
                hbb_common::throttled_log!(LOG_INTERVAL, warn, "Android video JNI failed: {e}");
                false
            }
        }
    }
}

impl Drop for Codec {
    fn drop(&mut self) {
        if let Err(e) = with_env(|env| env.call_method(&self.object, "close", "()V", &[])?.v()) {
            hbb_common::throttled_log!(LOG_INTERVAL, warn, "Android decoder close failed: {e}");
        }
    }
}

#[no_mangle]
pub extern "system" fn Java_ffi_FFI_android420ToArgb(
    env: JNIEnv, _ffi: JObject, y: JByteBuffer, u: JByteBuffer, v: JByteBuffer, dst: JByteBuffer,
    ys: i32, us: i32, vs: i32, step: i32, w: i32, h: i32,
) -> jboolean {
    if !(2..=8192).contains(&w) || !(2..=8192).contains(&h) || w % 2 != 0 || h % 2 != 0
        || !matches!(step, 1 | 2)
    {
        return 0;
    }
    // Each plane is a direct slice starting at the crop origin. The last row
    // need not include padding, especially for interleaved chroma planes.
    let plane = |buf: &JByteBuffer, stride: i32, rows: i32, last: i32| {
        if stride < last || stride > 65536 {
            return None;
        }
        let need = (rows - 1) * stride + last;
        if env.get_direct_buffer_capacity(buf).ok()? < need as usize {
            return None;
        }
        env.get_direct_buffer_address(buf).ok()
    };
    let uv = (w / 2 - 1) * step + 1;
    let (Some(y), Some(u), Some(v), Some(dst)) = (
        plane(&y, ys, h, w), plane(&u, us, h / 2, uv),
        plane(&v, vs, h / 2, uv), plane(&dst, w * 4, h, w * 4),
    ) else {
        return 0;
    };
    // The Image remains acquired for this call, and dst is the distinct
    // caller-owned RGB allocation checked above.
    let result = unsafe { Android420ToARGB(y, ys, u, us, v, vs, step, dst, w * 4, w, h) };
    (result == 0).into()
}
