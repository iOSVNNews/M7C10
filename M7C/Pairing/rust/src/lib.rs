// GPL-3.0-or-later.
// A small C bridge over the MIT-licensed `idevice` remote-pairing API.

use std::ffi::{c_char, c_void, CStr, CString};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;
use tokio::sync::watch;

use idevice::remote_pairing::{PairableHost, PairableHostInfo, RpPairingFile, RpPairingSocket};
use tokio::net::TcpListener;
use tokio::time::{timeout, Duration};

pub type M7CPairingReadyCallback = Option<
    extern "C" fn(
        context: *mut c_void,
        service_id: *const c_char,
        port: u16,
        txt_keys: *const *const c_char,
        txt_values: *const *const c_char,
        txt_count: usize,
    ),
>;
pub type M7CPairingPinCallback = Option<extern "C" fn(context: *mut c_void, pin: *const c_char)>;

#[repr(C)]
pub struct M7CPairingSession {
    cancel: watch::Sender<bool>,
}

#[repr(C)]
pub struct M7CPairingResult {
    pub error: *mut c_char,
    pub device_name: *mut c_char,
    pub device_model: *mut c_char,
    pub device_udid: *mut c_char,
}

impl M7CPairingResult {
    fn empty() -> Self {
        Self {
            error: ptr::null_mut(),
            device_name: ptr::null_mut(),
            device_model: ptr::null_mut(),
            device_udid: ptr::null_mut(),
        }
    }
}

struct Callbacks {
    ready: M7CPairingReadyCallback,
    pin: M7CPairingPinCallback,
    context: *mut c_void,
}

unsafe impl Send for Callbacks {}

#[derive(Clone, Copy)]
struct CallbackContext(*mut c_void);

unsafe impl Send for CallbackContext {}

struct PairedDevice {
    name: String,
    model: String,
    udid: String,
}

unsafe fn input_string(value: *const c_char, default: &str) -> String {
    if value.is_null() {
        return default.to_owned();
    }
    CStr::from_ptr(value)
        .to_str()
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or(default)
        .to_owned()
}

fn c_string(value: impl Into<Vec<u8>>) -> *mut c_char {
    CString::new(value).unwrap_or_default().into_raw()
}

#[no_mangle]
pub extern "C" fn m7c_pairing_session_new() -> *mut M7CPairingSession {
    let (cancel, _) = watch::channel(false);
    Box::into_raw(Box::new(M7CPairingSession { cancel }))
}

#[no_mangle]
pub unsafe extern "C" fn m7c_pairing_session_run(
    session: *mut M7CPairingSession,
    output_path: *const c_char,
    ready_callback: M7CPairingReadyCallback,
    pin_callback: M7CPairingPinCallback,
    context: *mut c_void,
    result: *mut M7CPairingResult,
) -> i32 {
    if session.is_null() || result.is_null() {
        return 2;
    }
    *result = M7CPairingResult::empty();

    let output_path = input_string(output_path, "rp_pairing_file.plist");
    let callbacks = Callbacks {
        ready: ready_callback,
        pin: pin_callback,
        context,
    };
    let mut cancellation = (*session).cancel.subscribe();

    let runtime = match tokio::runtime::Builder::new_multi_thread().enable_all().build() {
        Ok(runtime) => runtime,
        Err(error) => {
            (*result).error = c_string(format!("Could not start pairing: {error}"));
            return 1;
        }
    };

    let outcome = catch_unwind(AssertUnwindSafe(|| {
        runtime.block_on(timeout(
            Duration::from_secs(300),
            run_pairing(output_path, callbacks, &mut cancellation),
        ))
    }));

    match outcome {
        Ok(Ok(Ok(device))) => {
            (*result).device_name = c_string(device.name);
            (*result).device_model = c_string(device.model);
            (*result).device_udid = c_string(device.udid);
            0
        }
        Ok(Ok(Err(error))) => {
            (*result).error = c_string(error);
            1
        }
        Ok(Err(_)) => {
            (*result).error = c_string("Pairing timed out after five minutes. Start again to retry.");
            1
        }
        Err(_) => {
            (*result).error = c_string("Pairing stopped after an internal error.");
            1
        }
    }
}

async fn run_pairing(
    output_path: String,
    callbacks: Callbacks,
    cancellation: &mut watch::Receiver<bool>,
) -> Result<PairedDevice, String> {
    let listener = TcpListener::bind(SocketAddr::new(
        IpAddr::V4(Ipv4Addr::UNSPECIFIED),
        0,
    ))
    .await
    .map_err(|error| format!("Could not open the pairing service: {error}"))?;
    let port = listener
        .local_addr()
        .map_err(|error| format!("Could not read the pairing port: {error}"))?
        .port();

    let name = "M7C10";
    let model = "Mac17,7";
    let mut pairing_file = RpPairingFile::generate(name);
    let host_info = PairableHostInfo::generate(name, model);
    let service_id = pairing_file.identifier.clone();
    publish_ready(&callbacks, &service_id, port, &host_info);

    let (stream, _) = tokio::select! {
        result = listener.accept() => result.map_err(|error| format!("Pairing connection failed: {error}"))?,
        _ = wait_for_cancel(cancellation) => return Err("Pairing cancelled.".to_owned()),
    };

    let mut host = PairableHost::new(RpPairingSocket::new_device(stream), host_info);
    let pin_callback = callbacks.pin;
    let context = CallbackContext(callbacks.context);
    let peer = tokio::select! {
        result = host.accept(&mut pairing_file, move |pin| async move {
            if let Some(callback) = pin_callback {
                if let Ok(pin) = CString::new(pin) {
                    callback(context.0, pin.as_ptr());
                }
            }
        }) => result.map_err(|error| format!("Pairing failed: {error}"))?,
        _ = wait_for_cancel(cancellation) => return Err("Pairing cancelled.".to_owned()),
    };

    pairing_file
        .write_to_file(&output_path)
        .await
        .map_err(|error| format!("Could not save the pairing file: {error}"))?;

    Ok(PairedDevice {
        name: peer.name,
        model: peer.model,
        udid: peer.remotepairing_udid,
    })
}

async fn wait_for_cancel(cancellation: &mut watch::Receiver<bool>) {
    loop {
        if *cancellation.borrow() {
            return;
        }
        if cancellation.changed().await.is_err() {
            return;
        }
    }
}

fn publish_ready(callbacks: &Callbacks, service_id: &str, port: u16, host_info: &PairableHostInfo) {
    let Some(callback) = callbacks.ready else { return };
    let records = host_info.mdns_txt_records(service_id);
    let mut keys: Vec<CString> = Vec::with_capacity(records.len());
    let mut values: Vec<CString> = Vec::with_capacity(records.len());
    for (key, value) in &records {
        keys.push(CString::new(key.as_str()).unwrap_or_default());
        values.push(CString::new(value.as_str()).unwrap_or_default());
    }
    let key_ptrs: Vec<*const c_char> = keys.iter().map(|value| value.as_ptr()).collect();
    let value_ptrs: Vec<*const c_char> = values.iter().map(|value| value.as_ptr()).collect();
    let Ok(service_id) = CString::new(service_id) else { return };
    callback(
        callbacks.context,
        service_id.as_ptr(),
        port,
        key_ptrs.as_ptr(),
        value_ptrs.as_ptr(),
        records.len(),
    );
}

#[no_mangle]
pub unsafe extern "C" fn m7c_pairing_session_cancel(session: *mut M7CPairingSession) {
    if !session.is_null() {
        (*session).cancel.send_replace(true);
    }
}

#[no_mangle]
pub unsafe extern "C" fn m7c_pairing_session_free(session: *mut M7CPairingSession) {
    if !session.is_null() {
        drop(Box::from_raw(session));
    }
}

#[no_mangle]
pub unsafe extern "C" fn m7c_pairing_result_free(result: *mut M7CPairingResult) {
    if result.is_null() {
        return;
    }
    for value in [
        (*result).error,
        (*result).device_name,
        (*result).device_model,
        (*result).device_udid,
    ] {
        if !value.is_null() {
            drop(CString::from_raw(value));
        }
    }
    *result = M7CPairingResult::empty();
}
