// SPDX-License-Identifier: GPL-3.0-or-later
// ARES's local-only WireGuard peer; cryptography is provided by BoringTun (BSD-3-Clause).
use boringtun::noise::{Tunn, TunnResult};
use boringtun::x25519::{PublicKey, StaticSecret};
use std::net::{Ipv4Addr, SocketAddr, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::{Duration, Instant};

static ACTIVE: AtomicBool = AtomicBool::new(false);
static START: Mutex<()> = Mutex::new(());
const CLIENT: [u8; 4] = [10, 7, 0, 10];
const TARGET: [u8; 4] = [10, 7, 0, 1];

// Only the intended IPv4 point-to-point network can be reflected.
// Swapping the two addresses preserves both the IP and transport checksums.
fn reflect(packet: &mut [u8]) -> bool {
    if packet.len() < 20 || packet[0] != 0x45 ||
        !matches!(packet[9], 6 | 17) ||
        packet[12..16] != CLIENT || packet[16..20] != TARGET ||
        usize::from(u16::from_be_bytes([packet[2], packet[3]])) != packet.len() {
        return false;
    }
    packet[12..16].copy_from_slice(&TARGET);
    packet[16..20].copy_from_slice(&CLIENT);
    true
}

fn serve(socket: UdpSocket, private: [u8; 32], peer: [u8; 32]) {
    struct Reset;
    impl Drop for Reset { fn drop(&mut self) { ACTIVE.store(false, Ordering::Release); } }
    let _reset = Reset;
    let mut tunnel = Tunn::new(StaticSecret::from(private), PublicKey::from(peer), None, None, 1, None);
    let mut received = vec![0u8; 65536];
    let mut plaintext = vec![0u8; 65600];
    let mut encrypted = vec![0u8; 65600];
    let mut endpoint: Option<SocketAddr> = None;
    let mut next_tick = Instant::now();
    loop {
        if let Ok((size, from)) = socket.recv_from(&mut received) {
            if !from.ip().is_loopback() || size < 4 { continue; }
            let result = tunnel.decapsulate(Some(from.ip()), &received[..size], &mut plaintext);
            match result {
                TunnResult::WriteToNetwork(reply) => {
                    // A completed initial handshake produces a response (type 2).
                    // Cookie challenges must not change the selected endpoint.
                    if reply.first() == Some(&2) { endpoint = Some(from); }
                    let _ = socket.send_to(reply, from);
                    for _ in 0..256 {
                        match tunnel.decapsulate(None, &[], &mut encrypted) {
                            TunnResult::WriteToNetwork(out) => { let _ = socket.send_to(out, from); }
                            _ => break,
                        }
                    }
                }
                TunnResult::WriteToTunnelV4(packet, _) => {
                    if reflect(packet) {
                        endpoint = Some(from);
                        if let TunnResult::WriteToNetwork(out) = tunnel.encapsulate(packet, &mut encrypted) {
                            let _ = socket.send_to(out, from);
                        }
                    }
                }
                _ => {}
            }
        }
        if Instant::now() >= next_tick {
            next_tick = Instant::now() + Duration::from_secs(1);
            if let Some(to) = endpoint {
                if let TunnResult::WriteToNetwork(out) = tunnel.update_timers(&mut encrypted) {
                    let _ = socket.send_to(out, to);
                }
            }
        }
    }
}

/// Starts a peer on localhost. Both arguments point to exactly 32 readable bytes.
/// No device pairing credential or Steam credential enters this library.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ares_wireguard_start(private: *const u8, peer: *const u8) -> i32 {
    if private.is_null() || peer.is_null() { return 1; }
    let Ok(_lock) = START.lock() else { return 2; };
    if ACTIVE.load(Ordering::Acquire) { return 0; }
    let Ok(socket) = UdpSocket::bind((Ipv4Addr::LOCALHOST, 51821)) else { return 3; };
    if socket.set_read_timeout(Some(Duration::from_millis(200))).is_err() { return 4; }
    let private = unsafe { std::ptr::read(private.cast::<[u8; 32]>()) };
    let peer = unsafe { std::ptr::read(peer.cast::<[u8; 32]>()) };
    ACTIVE.store(true, Ordering::Release);
    if std::thread::Builder::new().name("ares-loopback".into()).spawn(move || serve(socket, private, peer)).is_err() {
        ACTIVE.store(false, Ordering::Release);
        return 5;
    }
    0
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reflection_is_local_only() {
        let mut ip = [0u8; 40];
        ip[0] = 0x45;
        ip[2..4].copy_from_slice(&40u16.to_be_bytes());
        ip[9] = 6;
        ip[12..16].copy_from_slice(&CLIENT);
        ip[16..20].copy_from_slice(&TARGET);
        assert!(reflect(&mut ip));
        assert_eq!(&ip[12..16], &TARGET);
        assert_eq!(&ip[16..20], &CLIENT);
        assert!(!reflect(&mut ip));
        ip[12..16].copy_from_slice(&CLIENT);
        ip[16..20].copy_from_slice(&[8,8,8,8]);
        assert!(!reflect(&mut ip));
        assert!(!reflect(&mut ip[..19]));
    }
}
