<?php

/*
 * qubes.inc: Qubes OS netvm support for OPNsense.
 * Registers the pf anchors the Qubes netvm scripts fill (vif anti-spoofing, qubes-firewall rules per
 * client, NAT and the DNS redirect for clients, and the netvm's rules after them), at the head of
 * OPNsense's ruleset, so they are kept in every ruleset OPNsense writes and are evaluated before
 * OPNsense's own rules.
 *
 * Design contract notes:
 * - Head anchors with quick rules enforce Qubes client isolation and qvm-firewall policies ahead of
 *   OPNsense GUI filter rules.
 * - NAT/NAT66 tracks the single selected Qubes/OPNsense uplink; multi-WAN or tunnel uplinks require
 *   explicit OPNsense NAT configuration.
 * - qubes_newwanip() runs synchronously when OPNsense dispatches newwanip/dns events; the invoked
 *   script serializes via lockf -k -t60.
 */

function qubes_firewall(\OPNsense\Firewall\Plugin $fw)
{
    $fw->registerAnchor('qubes-rdr/*', 'rdr', 0, 'head');
    $fw->registerAnchor('qubes-nat/*', 'nat', 0, 'head');
    $fw->registerAnchor('qubes-vif/*', 'fw', 0, 'head');
    $fw->registerAnchor('qubes-firewall/*', 'fw', 1, 'head');
    $fw->registerAnchor('qubes-tail/*', 'fw', 2, 'head');
}

// rc.newwanip calls plugins_configure after updating routes and the filter.
// Dispatch our hook explicitly. No interface name is passed to the shell.
function qubes_configure()
{
    return [
        'newwanip' => ['qubes_newwanip:2'],
        'dns' => ['qubes_newwanip:2'],
    ];
}

function qubes_newwanip($verbose = false, $interfaces = [])
{
    if (!is_array($interfaces)) {
        $interfaces = [];
    }
    $hook = '/usr/local/etc/rc.syshook.d/newwanip/50-qubes-newwanip';
    if (is_executable($hook)) {
        exec($hook, $output, $status);
        if ($status !== 0) {
            log_msg("Qubes WAN/DNS refresh failed (exit $status)", LOG_ERR);
        }
    }
}
