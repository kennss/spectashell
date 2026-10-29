//
//  @file        MachineSystem.swift
//  @description What a cloud machine runs and whom it logs in as, from what its provider says (Docs/design/06-SYNC.md
//               §2): DigitalOcean's image distribution ("Ubuntu", "Rocky Linux"), AWS's image name ("ubuntu/images/…",
//               "al2023-ami-…") — as the names SDCore's probe gives (/etc/os-release's ID), so the logo is the one the
//               probe would show, and the image's login user by its maker's custom.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  The users are the images' makers' (AWS's "Connect to your Linux instance" list): ubuntu on Ubuntu, admin on Debian,
//  ec2-user on Amazon Linux, RHEL, SUSE and FreeBSD, rocky, fedora, centos; DigitalOcean's images log in as root, but
//  for FreeBSD's (freebsd). An image not known logs in as its provider's default (root, ec2-user).
//

import Foundation

enum MachineSystem {
    /// A DigitalOcean image's system and user.
    static func digitalOcean(distribution: String) -> (os: String, user: String) {
        let os = switch distribution.lowercased() {
        case "ubuntu": "ubuntu"
        case "debian": "debian"
        case "centos", "centos stream": "centos"
        case "fedora": "fedora"
        case "rocky linux", "rockylinux": "rocky"
        case "almalinux": "almalinux"
        case "freebsd": "freebsd"
        case "arch linux": "arch"
        default: ""
        }
        return (os, os == "freebsd" ? "freebsd" : "root")
    }

    /// An AWS image's system and user, from its name and platform ("windows").
    static func aws(imageName: String, platform: String) -> (os: String, user: String) {
        if platform.lowercased() == "windows" { return ("windows", "Administrator") }
        let name = imageName.lowercased()
        let known: [(String, String, String)] = [
            ("ubuntu", "ubuntu", "ubuntu"),
            ("debian", "debian", "admin"),
            ("al2023", "amzn", "ec2-user"),
            ("amzn", "amzn", "ec2-user"),
            ("rhel", "rhel", "ec2-user"),
            ("redhat", "rhel", "ec2-user"),
            ("rocky", "rocky", "rocky"),
            ("almalinux", "almalinux", "ec2-user"),
            ("centos", "centos", "centos"),
            ("fedora", "fedora", "fedora"),
            ("suse", "sles", "ec2-user"),
            ("sles", "sles", "ec2-user"),
            ("freebsd", "freebsd", "ec2-user"),
        ]
        for (mark, os, user) in known where name.contains(mark) { return (os, user) }
        return ("", "ec2-user")
    }
}
