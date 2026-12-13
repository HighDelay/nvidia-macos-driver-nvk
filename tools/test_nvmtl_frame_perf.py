import unittest
import xml.etree.ElementTree as ET

from nvmtl_frame_perf import cadence, summarize


class FramePerformance(unittest.TestCase):
    def test_completion_status_and_process(self):
        node = ET.fromstring("""
            <node>
              <schema name="ca-client-presented-handler">
                <col><mnemonic>timestamp</mnemonic></col>
                <col><mnemonic>thread</mnemonic></col>
                <col><mnemonic>drawable-id</mnemonic></col>
                <col><mnemonic>status</mnemonic></col>
                <col><mnemonic>process</mnemonic></col>
              </schema>
              <row><time>0</time><thread><process id="1"><pid>42</pid></process></thread>
                <drawable>1</drawable><code id="2">2</code><process ref="1"/></row>
              <row><time>5000000</time><thread/><drawable>2</drawable><code>3</code><process ref="1"/></row>
              <row><time>9000000</time><thread/><drawable>3</drawable><code ref="2"/><process><pid>43</pid></process></row>
              <row><time>10000000</time><thread/><drawable>4</drawable><code ref="2"/><process ref="1"/></row>
            </node>
        """)
        result = summarize([node], 42)
        self.assertEqual(result["drawable_completion_status_counts"], {2: 2, 3: 1})
        self.assertEqual(result["displayed_frames"]["cadence"]["rate_hz"], 100)
        self.assertIsNone(summarize([node], 43)["displayed_frames"]["cadence"])

    def test_tail(self):
        self.assertIsNone(cadence([0, 10000000])["one_percent_low_hz"])
        stats = cadence([i * 10000000 for i in range(100)] + [1090000000])
        self.assertEqual(stats["one_percent_low_hz"], 10)
        self.assertEqual(stats["p99_ms"], 10.9)

    def test_tail_rounds_slowest_count_up(self):
        intervals_ms = [10] * 148 + [100, 20]
        times = [0]
        for interval in intervals_ms:
            times.append(times[-1] + interval * 1000000)
        stats = cadence(times)
        self.assertEqual(stats["one_percent_low_hz"], round(1000 / 60, 2))


if __name__ == "__main__":
    unittest.main()
