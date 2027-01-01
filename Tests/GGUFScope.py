"""Exercise the resident, pipe-only GGUF process against local LFM3 weights.

python3 -IB Tests/GGUFScope.py [--worker path/to/LocalGGUF] [--q4 stock.gguf] [--q8 compact.gguf]
The fixture is offline. No airline request, tool execution, or model download.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess
import threading

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_WORKER = ROOT / 'build/Reflect Forge.app/Contents/Helpers/LocalGGUF'
DEFAULT_Q8 = ROOT.parent / 'Reflect Models/LFM3-Omni-2B-Compact-Q8_0.gguf'
DEFAULT_Q4 = ROOT / 'build/0915/LFM3-Omni-2B-Q4_K_M.gguf'

GOAL = ('Find the cheapest round-trip Etihad flight from New York (JFK) to Bangkok (BKK) for one adult '
        'in economy, departing 2027-01-25 and returning 2027-02-01. Show me the total in USD, flight '
        'numbers, local times and layovers in chat. Do not book.')
ROUTE = GOAL + '\nReturn only the origin and destination airport codes separated by a space.'
RETRY = ('Origin airport: JFK\nDestination airport: BKK\n'
         'Return only the two airport codes in order, separated by a space.')
OUTBOUND = ('These flights tie at the cheapest price. Choose the shortest duration in minutes. '
            'Return only its flight numbers separated by a space.\n'
            'EY2 EY400 USD 434.00 1240 min\nEY2 EY1044 USD 434.00 1695 min\nEY2 EY404 USD 434.00 1955 min')
INBOUND = ('This flight has the lowest USD price. Confirm it by copying only the flight numbers separated by '
           'a space.\nEY405 EY3 USD 476.00 2180 min')


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def exercise(worker, model, compact):
    require(model.is_file(), f'Missing fixture {model.name}')
    with subprocess.Popen([str(worker), str(model)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, text=True, encoding='utf8') as process:
        def frame():
            line = process.stdout.readline()
            require(line.startswith('REFLECT '), 'Invalid frame or worker stopped')
            return json.loads(line[8:])

        def call(name, prompt, scope='project-A/chat-A', expected=None, hit=None):
            messages = [{'role': 'user', 'content': prompt}] if isinstance(prompt, str) else prompt
            body = {'messages': messages}
            if scope is not None:
                body['cacheScope'] = scope
            process.stdin.write(json.dumps(body) + '\n')
            process.stdin.flush()
            chunks = []
            result = frame()
            while 'token' in result:
                chunks.append(result['token'])
                result = frame()
            require(result.get('done') is True, f'{name} failed to complete')
            for field in ['promptMS', 'generateMS', 'promptTokens', 'generatedTokens', 'cachedTokens']:
                require(type(result.get(field)) is int and result[field] >= 0, f'{name} missing {field}')
            cached = result['cachedTokens']
            require(0 <= cached < result['promptTokens'], 'Reused last logits or exceeded prompt length')
            if hit is not None:
                require((cached > 0) == hit, f'{name} unexpected cache state')
            answer = ''.join(chunks).strip()
            require(answer and not re.search(r'</?(think|thinking|reasoning|analysis)>', answer, re.I),
                    'Unexpected empty answer or raw tags')
            if expected is not None:
                require(answer == expected, f'{name} incorrect answer')
            print(name, result['promptTokens'], 'tokens,', cached, 'reused,',
                  result['promptMS'], 'ms prompt,', result['generateMS'], 'ms generation', flush=True)
            return answer, result['promptTokens']

        deadline = threading.Timer(180, process.kill)
        deadline.start()
        try:
            ready = frame()
            require(ready.get('ready') is True and type(ready.get('loadMS')) is int, 'Missing load timing')
            print('Compact Q8' if compact else 'Stock Q4', 'ready in', ready['loadMS'], 'ms', flush=True)
            _, tokens = call('Route', ROUTE, expected='JFK BKK', hit=False)
            call('Outbound', OUTBOUND, expected='EY2 EY400', hit=True if compact else None)
            call('Return', INBOUND, expected='EY405 EY3')
            call('Repeat', INBOUND, expected='EY405 EY3', hit=True)
            call('Other chat', INBOUND, 'project-A/chat-B', 'EY405 EY3', False)
            call('Other project', INBOUND, 'project-B/chat-B', 'EY405 EY3', False)
            call('No scope', INBOUND, None, 'EY405 EY3', False)
            call('Disabled', INBOUND, '', 'EY405 EY3', False)
            call('Back to original', ROUTE, expected='JFK BKK', hit=False)
            turns = [{'role': 'user', 'content': ROUTE},
                     {'role': 'assistant', 'content': 'JFK BKK'},
                     {'role': 'user', 'content': 'Which was the destination? Only the code.'}]
            # Compact may dynamically change its system prefix between turns.
            call('Follow-up', turns, expected='BKK', hit=None if compact else True)
            labeled, _ = call('Labeled route', '[J]\n' + ROUTE)
            # Always exercise the retry prompt, even when the first answer is valid.
            call('Approved fields', RETRY, expected='JFK BKK')
            print('Labeled route needed retry' if labeled != 'JFK BKK' else 'Labeled route passed directly')
            process.stdin.close()
            require(process.wait(timeout=10) == 0, 'Worker returned a failure')
            return tokens
        finally:
            deadline.cancel()
            if process.poll() is None:
                process.kill()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--worker', type=Path, default=DEFAULT_WORKER)
    parser.add_argument('--q4', type=Path, default=DEFAULT_Q4)
    parser.add_argument('--q8', type=Path, default=DEFAULT_Q8)
    args = parser.parse_args()
    # Mirror the route retry in FareSearch.authorizeRoute. Guard against stale wording.
    swift = (ROOT / 'Sources/FareSearch.swift').read_text()
    retry = RETRY.replace('JFK', r'\(query.from)').replace('BKK', r'\(query.to)').replace('\n', r'\n')
    require(retry in swift, 'Update fixture for revised route confirmation')
    q8_count = exercise(args.worker, args.q8, True)
    q4_count = exercise(args.worker, args.q4, False)
    require(q8_count - q4_count == 50, 'Expected the Compact template’s additional 50 tokens')
    print('PASS LFM3 templates, scoped cache, changed turns, route confirmations, timings and shutdown')
