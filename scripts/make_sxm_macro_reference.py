"""Export the actual 93feea4 CModel raw-macro unit-test packer to four readmemh rows per profile."""
import argparse
import io
from pathlib import Path
import subprocess as sp
import zipfile

REV="93feea4505d5bcea2fe852192e1e71f54e05cde2"
ROOT=Path(__file__).resolve().parents[1]
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("out",type=Path);p.add_argument("--cmodel",type=Path,default=ROOT.parent/"FTLPU-CMODEL")
    a=p.parse_args();out=a.out.resolve();src=out/"reference";src.mkdir(parents=True,exist_ok=False)
    items=["include","cmake","config","tests/subsystem/sxm/mem_vector_rotate_test.cpp"]
    with zipfile.ZipFile(io.BytesIO(sp.check_output(["git","archive","--format=zip",REV,*items],cwd=a.cmodel))) as z:
        z.extractall(src)
    fixture=(src/items[-1]).read_text()
    pack=fixture.split("    std::vector<IcuRawImemWord96> image(2);",1)[1].split("    auto test =",1)[0]
    # Reuse both the upstream statement sequence and its production native operand encoder.
    (out/"pack.cpp").write_text('#include "ftlpu/core/instruction_codec.hpp"\n#include <cstdio>\nusing namespace ftlpu;\n'
        'void pack(SxmInstruction op,unsigned interval){struct Row{uint32_t lanes[3]{};}; Row image[2]{};\n'
        +pack+'for(auto &r:image)std::printf("%08x%08x%08x\\n",r.lanes[2],r.lanes[1],r.lanes[0]);}\n'
        'int main(){pack(SxmInstruction::LocalTranspose({2},{6}),hw::kLanesPerTile);'
        'pack(SxmInstruction::VectorRotate({4},{8},hw::kTileRows-1),1);}\n')
    for t,profile in [(2,"16"),(4,"32"),(8,"64")]:
        build=out/f"T{t}";build.mkdir()
        c=(src/"cmake/FTLPUHardwareConfig.cmake").as_posix()
        conf=(src/f"config/ftlpu-rtl-lpu{profile}.json").as_posix()
        header=(build/"ftlpu/core/hardware_config.hpp").as_posix()
        cm=build/"configure.cmake";cm.write_text(f'cmake_minimum_required(VERSION 3.20)\ninclude("{c}")\nftlpu_generate_hardware_config("{conf}" "{header}")\n')
        sp.run(["cmake","-P",str(cm)],check=True,cwd=build)
        exe=build/"pack.exe"
        sp.run(["g++","-std=c++20","-O0","-static","-I",str(build),"-I",str(src/"include"),str(out/"pack.cpp"),"-o",str(exe)],check=True)
        data=sp.check_output([str(exe)],text=True);(build/"reference.hex").write_text(data)
        print(t,data,flush=True)
if __name__=="__main__":main()
