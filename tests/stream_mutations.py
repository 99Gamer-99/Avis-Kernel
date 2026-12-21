"""Perturb a private build, check the specific result and replay after repair."""
from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile

import stream_cases


def main(goose, qemu):
    program = str(Path(shutil.which(qemu) or qemu).resolve(strict=True))
    env = dict(os.environ, GOOSE=goose, QEMU=program, ARGS='-s , 3')
    for var in ('MAKEFLAGS', 'MFLAGS', 'MAKEOVERRIDES'):
        env.pop(var, None)
    with tempfile.TemporaryDirectory(dir='build') as project:
        dst = Path(project)
        for d in ('src', 'arch', 'user'):
            shutil.copytree(d, dst/d)
        for file in ('Makefile', 'kernel.goose'):
            shutil.copy(file, dst)
        (dst/'tests/progs').mkdir(parents=True)
        shutil.copy('tests/progs/hello-static.S', dst/'tests/progs')
        for file in ['stream.mk', 'stream.py', 'console.mk']:
            shutil.copy(Path('tests')/file, dst/'tests')
        stream_cases.create(dst)
        # Only a complete guest shutdown and an expected command result
        # count as detection. A build failure or timeout fails the test.
        for label, file, old, new, sample, broken, repaired in [
            ('wide', 'user/squash.goose', 'base = section+64*n;', 'base = (section+64*n) & 0xffffffff;',
             'wide', 'AppImage header error\n\nCikis 64', '1,2,3\n\nCikis 0'),
            ('links', 'user/squash.goose', 'if kind == 3 || kind == 10 {', 'if kind == 10 {',
             'linked', 'AppRun missing or unsupported\n\nCikis 65', '1,2,3\n\nCikis 0'),
            ('script', 'user/package.goose', 'if file_bytes >= 6144', 'if file_bytes >= 4096',
             'script', 'Cikis 7', '/AppRun /input -s 3\n\nCikis 0'),
            ('codec', 'user/squash.goose', 'codec != 4 {', 'codec != 5 {',
             'xz', 'AppImage header error\n\nCikis 64', '1,2,3\n\nCikis 0'),
            ('elf-tail', 'user/elfstream.goose', '    return end;', '    return total;',
             'sparse', 'Cikis 8', '1,2,3\n\nCikis 0'),
            ('static-pie', 'src/application.goose', 'if !stream_boot { return 48; }', 'if stream_boot { return 48; }',
             'pie-hello', 'ELF errno 8\n\nCikis 126', 'Merhaba\n\nCikis 42'),
        ]:
            source = dst/file
            original = source.read_text()
            if original.count(old) != 1:
                raise RuntimeError(f'{label} mutation anchor changed')
            for altered, expect in [(True, broken), (False, repaired)]:
                source.write_text(original.replace(old, new) if altered else original)
                env['INPUT'] = str(Path('build/pie-hello').resolve()) if sample == 'pie-hello' else sample
                env['ARGS'] = '42' if sample == 'pie-hello' else '-s , 3'
                subprocess.run(['make', '-s', 'stream-probe'], cwd=dst, env=env,
                               check=True, stdout=subprocess.DEVNULL)
                log = (dst/'build/stream-probe.log').read_text()
                result = log.split('avis> run /paket ', 1)[1].split('avis> exit', 1)[0]
                if '\n'+expect+'\n' not in result or 'APP EXIT 0 REAP ' not in log:
                    raise RuntimeError(f'{label} expected {expect!r}, got {result!r}')
            print(f'{label}: detected, restored, passed', flush=True)


if __name__ == '__main__':
    main(*sys.argv[1:])
