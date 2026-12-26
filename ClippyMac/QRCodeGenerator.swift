import AppKit
import CoreImage
import Darwin
import Foundation

enum QRCodeGenerator {
    static func makeImage(from string: String, dimension: CGFloat = 240) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let scaleX = dimension / output.extent.size.width
        let scaleY = dimension / output.extent.size.height
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

enum NetworkAddressHelper {
    struct LocalAddress: Identifiable, Hashable {
        let id: String
        let interfaceName: String
        let ip: String
        let isTailscale: Bool
    }

    static func localIPv4Addresses() -> [LocalAddress] {
        var addresses: [LocalAddress] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(first) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let addr = current.pointee
            let flags = Int32(addr.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback, let sa = addr.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    sa,
                    socklen_t(sa.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostname)
                    let iface = String(cString: addr.ifa_name)
                    let isTS = isTailscaleIPv4(ip)
                    if isTS || isPrivateLANIPv4(ip) {
                        addresses.append(LocalAddress(id: "\(iface)-\(ip)", interfaceName: iface, ip: ip, isTailscale: isTS))
                    }
                }
            }
            ptr = addr.ifa_next
        }

        // Prefer LAN first, then Tailscale; deduplicate by IP.
        var seen = Set<String>()
        return addresses
            .sorted { lhs, rhs in
                if lhs.isTailscale != rhs.isTailscale {
                    return !lhs.isTailscale && rhs.isTailscale
                }
                return lhs.interfaceName < rhs.interfaceName
            }
            .filter { seen.insert($0.ip).inserted }
    }

    /// Carrier-grade NAT range used by Tailscale (100.64.0.0/10).
    static func isTailscaleIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 100 && parts[1] >= 64 && parts[1] <= 127
    }

    private static func isPrivateLANIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        return false
    }
}
