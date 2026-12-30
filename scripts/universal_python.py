"""Combine the two pinned CPython runtimes in a temporary macOS app bundle."""
import os
import subprocess
import sys
from pathlib import Path


def merge(arm, intel):
    def inventory(root):
        return {p.relative_to(root) for p in root.rglob('*') if p.is_file() or p.is_symlink()}

    files = inventory(arm)
    if files != inventory(intel):
        raise ValueError('Runtime files differ between architectures')
    for rel in sorted(files):
        dest, other = arm / rel, intel / rel
        if dest.is_symlink() or other.is_symlink():
            if os.readlink(dest) != os.readlink(other):
                raise ValueError(f'Runtime symlink mismatch: {rel}')
        elif rel == Path('bin/python3.12') or rel.suffix in {'.dylib', '.so'}:
            combined = dest.with_name(dest.name + '.universal')
            subprocess.run(['lipo', '-create', dest, other, '-output', combined], check=True)
            architectures = subprocess.check_output(['lipo', '-archs', combined], text=True)
            if set(architectures.split()) != {'arm64', 'x86_64'}:
                raise ValueError(f'Incomplete runtime architectures: {rel}')
            combined.chmod(dest.stat().st_mode & 0o777)
            combined.replace(dest)
        elif rel.name == '_sysconfigdata__darwin_darwin.py':
            # CPython reads build_time_vars at runtime. Keep both target configs.
            dest.replace(dest.with_name('_mactools_arm64.py'))
            dest.with_name('_mactools_x86_64.py').write_bytes(other.read_bytes())
            dest.write_text('import os\n'
                            'if os.uname().machine == "arm64":\n'
                            '    from _mactools_arm64 import build_time_vars\n'
                            'else:\n'
                            '    from _mactools_x86_64 import build_time_vars\n')
        elif dest.read_bytes() != other.read_bytes():
            raise ValueError(f'Unexpected platform-specific file: {rel}')


if __name__ == '__main__':
    merge(Path(sys.argv[1]), Path(sys.argv[2]))
