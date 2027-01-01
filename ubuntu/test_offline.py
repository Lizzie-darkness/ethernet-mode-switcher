"""No root, real adapter operations, external probes or systemd calls."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, call, patch

import ems
import monitor
import network

PAIR = dict(wifi="wlan0", lan="eno1", radio="a", port="b", profile="wifi-id",
            profile_lan="lan-id", mode="shared", original="previous-id")


class PolicyTests(unittest.TestCase):
    def setUp(self):
        self.log = monitor.History(":memory:")
        self.addCleanup(self.log.db.close)
        self.net = Mock()
        self.sleep = patch("monitor.time.sleep").start()
        self.addCleanup(patch.stopall)

    def simulate(self, *states):
        self.net.inspect.side_effect = [dict(status=s, dhcp="10.0.0.1") for s in states]
        return monitor.check(self.net, self.log)

    def test_false_alarm(self):
        self.assertEqual(self.simulate("Offline", "Offline", "Online"), "Online")
        self.net.repair.assert_not_called()
        self.assertEqual(self.sleep.call_args_list, [call(5), call(5)])
        self.simulate("GatewayDown", "Offline")
        self.net.repair.assert_not_called()

    def test_replay(self):
        with patch("monitor.time.time", return_value=1700000000+1000):
            self.simulate("Offline", "Offline", "Offline", "NoLeaseOrRoute", "NoLeaseOrRoute")
        self.assertEqual(self.sleep.call_args_list, [call(5), call(5), call(3), call(12)])
        with patch("monitor.time.time", return_value=1700000000+1119):
            self.simulate("NoLeaseOrRoute")
        self.net.repair.assert_called_once_with("Reconnect", self.log)
        with patch("monitor.time.time", return_value=1700000000+1120):
            self.simulate(*(["NoLeaseOrRoute"] * 3 + ["Offline"] * 2))
        with patch("monitor.time.time", return_value=1700000000+1241):
            self.simulate("GatewayDown", "GatewayDown", "GatewayDown", "Online")
        self.assertEqual([item.args[0] for item in self.net.repair.call_args_list],
                         ["Reconnect", "Restart", "Reconnect"])
        events = list(self.log.recent(40))
        recovered = [row for row in events if "recovery_sec" in row]
        self.assertEqual(len(recovered), 1)
        self.assertEqual(recovered[0]["recovery_sec"], 241)
        self.assertEqual(recovered[0]["attempts"], 3)
        self.assertEqual(self.log.state["stage"], 0)

    def test_limits(self):
        for stage, seconds in enumerate((120, 120, 120, 300, 600)):
            state = {"wifi_at": 1000, "stage": stage}
            self.assertEqual(monitor.decision("Offline", state, 999 + seconds), "Wait")
            self.assertNotEqual(monitor.decision("Offline", state, 1000 + seconds), "Wait")
        self.assertEqual(monitor.decision("SharedServicesDown", {"lan_at": 1000}, 1299), "Wait")
        self.assertEqual(monitor.decision("SharedServicesDown", {"lan_at": 1000}, 1300), "RepairShare")

    def test_observation_only(self):
        for health in ("Receive", "OtherLAN", "OtherProfile", "OtherRoute", "CableDown",
                       "SubnetConflict", "DNSOrPortal", "RadioOff", "PartialServices"):
            self.simulate(health)
        self.net.repair.assert_not_called()

    def test_restart_preserves_cooldown(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "history.db"
            db = monitor.History(path)
            db.add("attempt", action="Reconnect")
            db.db.close()
            db = monitor.History(path)
            self.assertEqual(monitor.decision("Offline", db.state, monitor.time.time()), "Wait")
            db.db.close()

    def test_interrupted_attempt(self):
        self.net.repair.side_effect = network.Problem("failed")
        with self.assertRaises(network.Problem):
            self.simulate("Offline", "Offline", "Offline")
        self.assertEqual(list(self.log.recent(1))[0]["kind"], "attempt")
        self.simulate("Offline")
        self.assertEqual(self.net.repair.call_count, 1)


class BackendTests(unittest.TestCase):
    def test_radio(self):
        link = "Connected to 00:11:22:33:44:55 (on wlan0)\n\tfreq: 5220\n\tsignal: -65 dBm"
        self.assertEqual(network.radio(link), {"bssid": "00:11:22:33:44:55",
                                             "frequency_mhz": 5220, "signal_dbm": -65})
        self.assertFalse(network.radio("Not connected."))

    def test_local_ports(self):
        dns = 'UNCONN 0 0 192.168.137.1:53 0.0.0.0:* users:(("dnsmasq",pid=23,fd=5))'
        dhcp = 'UNCONN 0 0 0.0.0.0%eno1:67 0.0.0.0:* users:(("dnsmasq",pid=23,fd=4))'
        self.assertEqual(network.services(dns + "\n" + dhcp), "Online")
        self.assertEqual(network.services(dns.replace(":53", "%eno1:53") + "\n" + dhcp), "Online")
        self.assertEqual(network.services(dns.split("users:")[0] + "\n" + dhcp.split("users:")[0]),
                         "PartialServices")
        self.assertEqual(network.services(dns + "\n" + dhcp.replace("pid=23", "pid=1")), "PartialServices")
        self.assertEqual(network.services(""), "SharedServicesDown")

    @patch("network.run")
    def test_collision(self, run):
        run.return_value = json.dumps([{"dst": "192.168.0.0/16", "dev": "tun0"}])
        self.assertTrue(network.collision("eno1"))
        run.return_value = json.dumps([{"dst": "default"}, {"dst": "192.168.137.0/24", "dev": "eno1"}])
        self.assertFalse(network.collision("eno1"))

    def test_no_credentials_in_overlay(self):
        tree = {"network": {"wifis": {"wlan0": {"dhcp4": True, "access-points": {
            "sample": {"password": "dummy"}}}}, "ethernets": {"eno2": {"dhcp4": True}}}}
        data = ems.overlay(tree, "wlan0", "eno1")
        self.assertNotIn("dummy", json.dumps(data))
        self.assertNotIn("eno2", json.dumps(data))
        tree["network"]["ethernets"]["eno1"] = {"addresses": ["192.0.2.3/24"]}
        with self.assertRaises(network.Problem):
            ems.overlay(tree, "wlan0", "eno1")

    @patch("network.activate")
    @patch("network.active", return_value="unrelated")
    @patch("network.identity", side_effect=["a", "b"])
    def test_foreign_profile(self, identity, active, activate):
        net = network.Network(PAIR)
        self.assertEqual(net.inspect()["status"], "OtherProfile")
        identity.side_effect = ["a", "b"]
        with self.assertRaises(network.Problem):
            net.repair("Connect", Mock())
        activate.assert_not_called()

    @patch("ems.protect_session")
    @patch("ems.identity", side_effect=["b", "a"])
    @patch("ems.active", side_effect=["lan-id", ""])
    @patch("ems.prop", return_value="eno1")
    @patch("ems.nm")
    @patch("ems.activate", side_effect=[network.Problem("DHCP"), None])
    @patch("ems.save")
    def test_failed_receive_restores_share(self, save, activate, nm, prop, active, identity, session):
        with self.assertRaises(network.Problem):
            ems.switch(PAIR, "auto", Mock())
        self.assertEqual(activate.call_args_list[-1], call("lan-id", "eno1"))
        self.assertEqual(nm.call_args_list[-1].args[:3], ("connection", "delete", "uuid"))
        self.assertNotEqual(nm.call_args_list[-1].args[-1], "lan-id")
        save.assert_not_called()


if __name__ == "__main__":
    unittest.main()
