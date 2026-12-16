"""Compatibility entry for the fixed port page/index regression (no MIU modes)."""
from pathlib import Path
import subprocess,sys
sys.exit(subprocess.call([sys.executable,'-B',Path(__file__).resolve().parents[1]/'dist/d_xsim.py',*sys.argv[1:]]))
