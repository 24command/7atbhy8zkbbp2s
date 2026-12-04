import io
import json
import sys
import unittest
from pathlib import Path
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from inspect_rpen_noise import inspect


def report(chart, assets=None):
    with ZipFile(io.BytesIO(), 'w') as z:
        z.writestr('song/chart.json', json.dumps(chart))
        for path, content in (assets or {}).items():
            z.writestr('song/' + path, content)
        return inspect(z, 'song/chart.json')


class NoiseInspectorTest(unittest.TestCase):
    def test_native_blocks_texture_and_extra_are_not_skin_bindings(self):
        chart = {'blockAreaList': [{'bottomLeftPercentage': {}}],
                 'judgeLineList': [{'Texture': 'shader/NoiseField'}]}
        self.assertEqual(report(chart, {'extra.json': 'not json', 'shader/NoiseField/config.json': '!'}),
                         {'nextAreaCounts': {}, 'layers': []})

    def test_layer_graph_and_external_texture(self):
        chart = {'blockAreaList': [{'bottomLeft': {}, 'topRight': {}, 'isInvert': True}],
                 'noiseAreaLayers': [{'id': 'other'}, {'id': 'default', 'skin': 'shader/Test', 'channel': 'low'}]}
        passes = [{'shader': 'edge.glsl', 'output': 'effects.r'},
                  {'shader': 'main.glsl', 'inputs': {'edgeRT': 'effects'}, 'output': '$screen'}]
        spec = {'version': 1, 'lowPerformance': {'targets': {'effects': {'format': 'rg8'}}, 'passes': passes}}
        files = {'shader/Test/config.json': json.dumps(spec), 'shader/Test/edge.glsl': '',
                 'shader/Test/main.glsl': 'uniform sampler2D grain;\n// @texture tex/n.png wrap=mirror'}
        first, layer = report(chart, files)['layers']
        self.assertEqual((first['areas'], layer['areas'], layer['inverted']), (0, 1, 1))
        self.assertEqual(layer['passes'], passes)
        self.assertEqual(layer['imageBindings']['main.glsl']['grain']['options'], ['wrap=mirror'])
        self.assertEqual(layer['absentFromArchive'], ['tex/n.png'])

    def test_fallback_is_not_reported_as_a_packaged_graph(self):
        chart = {'noiseAreaLayers': [{'id': 'default', 'skin': 'shader/NoiseField'}]}
        self.assertNotIn('passes', report(chart)['layers'][0])
        chart['noiseAreaLayers'][0]['skin'] = 'shader/Custom'
        self.assertEqual(report(chart)['layers'][0]['absentFromArchive'], ['main.glsl'])

    def test_unknown_and_duplicate_layer_ids(self):
        chart = {'noiseAreaLayers': [{'id': 'a'}], 'blockAreaList': [{'bottomLeft': {}}]}
        with self.assertRaisesRegex(ValueError, 'unknown noise layer'):
            report(chart)
        chart['noiseAreaLayers'] *= 2
        with self.assertRaisesRegex(ValueError, 'unique'):
            report(chart)


if __name__ == '__main__':
    unittest.main()
