#!/usr/bin/env python3
"""Lower a Swift-produced structural declaration using the previous capture engine."""
import copy
import json
from pathlib import Path
import re
import shutil
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'NetworkCapture'))
import probe

SYMBOLS = {
    'map': {'ScalarFunctions.twice', 'ScalarFunctions.plusOne'},
    'generate': {'ScalarFunctions.iota', 'ScalarFunctions.zero'},
}


def capture(doc):
    network = probe.Network()
    for buffer in doc['buffers']:
        if not re.fullmatch('[a-z][a-zA-Z0-9_]*', buffer['name']):
            raise ValueError('unsupported buffer name')
        network.external(buffer['name'], buffer['count'])
    records = {node['id']: node for node in doc['nodes']}
    if len(records) != len(doc['nodes']):
        raise ValueError('duplicate node identity')
    built, building = {}, set()

    def view(v):
        if v['owner'] != doc['owner']:
            raise ValueError('foreign view')
        return network.view(v['storage'], v['offset'], v['count'])

    def source(key):
        if key in built:
            return built[key]
        if key in building:
            raise ValueError('cyclic source')
        building.add(key)
        r = records[key]
        kind = r['kind']
        if kind == 'read':
            result = probe.read(view(r['view']))
        elif kind in SYMBOLS:
            name = r['function']
            if name not in SYMBOLS[kind]:
                raise ValueError('unregistered named scalar function')
            if kind == 'map':
                result = probe.mapped(source(r['upstream']), f'{name}($0)')
            else:
                result = probe.Source('generate', r['count'], f'{name}(i[0])')
        elif kind == 'gather':
            result = probe.gathered(source(r['upstream']), r['route'])
        else:
            raise ValueError('unknown combinator')
        if r['count'] < 0 or r['count'] != result.count:
            raise ValueError('inconsistent source extent')
        built[key] = result
        building.remove(key)
        return result

    for drain in doc['drains']:
        if drain['owner'] != doc['owner']:
            raise ValueError('foreign drain')
        sink = drain['sink']
        if sink['kind'] not in {'overwrite', 'add', 'discard'}:
            raise ValueError('unknown sink policy')
        network.drain(source(drain['source']),
                      probe.Sink(sink['kind'], view(sink['view']),
                                 tuple(sink['route']) if 'route' in sink else None))
    return network


def main():
    root = Path(sys.argv[1])
    docs = {mode: json.loads((root / f'{mode}.json').read_text())
            for mode in ('typed', 'builder', 'handles')}
    networks = {mode: capture(doc) for mode, doc in docs.items()}
    baseline = networks['typed']
    for mode, network in networks.items():
        assert network.describe() == baseline.describe(), mode
        assert network.emit() == baseline.emit(), mode
        assert network.drains[1][2] == {'a': 1}
        assert network.drains[3][4] == [0, 1, 2]
        assert network.drains[4][4] == [1, 3]
        assert network.drains[5][2] == {'a': 2}
        doc = docs[mode]
        shared = doc['drains'][1]['source']
        gather = next(n for n in doc['nodes'] if n['id'] == doc['drains'][2]['source'])
        assert gather['upstream'] == shared == doc['drains'][5]['source']
        package = root / mode
        package.mkdir(exist_ok=True)
        (package / 'Package.swift').write_text(probe.MANIFEST)
        (package / 'main.swift').write_text(probe.HEADER + network.emit() + probe.DRIVER)
        (package / 'network.txt').write_text(network.describe() + '\n')
        shutil.copyfile(Path(__file__).with_name('Scalars.swift'), package / 'Scalars.swift')
    # Mutations exercise the capture boundary, not numerical expected outputs.
    for mutation in ('overlap', 'route', 'symbol', 'identity', 'owner'):
        doc = copy.deepcopy(docs['typed'])
        if mutation == 'overlap':
            doc['drains'][1]['sink']['view'] = copy.deepcopy(next(n for n in doc['nodes'] if n['kind'] == 'read')['view'])
        elif mutation == 'route':
            next(n for n in doc['nodes'] if n['kind'] == 'gather')['route'][0] = 99
        elif mutation == 'symbol':
            next(n for n in doc['nodes'] if n['kind'] == 'map')['function'] = 'unregistered'
        elif mutation == 'identity':
            doc['nodes'].append(copy.deepcopy(doc['nodes'][0]))
        else:
            doc['drains'][0]['sink']['view']['owner'] = 'different program'
        try:
            capture(doc)
        except ValueError:
            pass
        else:
            raise AssertionError(f'accepted {mutation}')
    print('Three Swift declarations produce identical networks and numerical Swift.')
    print('Shared expression identity, time-dependent reads and five rejection cases passed.')
    print(baseline.describe())


if __name__ == '__main__':
    main()
