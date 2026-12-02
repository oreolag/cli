"""Shared local/remote rendering with JSON CMDB fixtures and hardware stubs."""
import json, os, subprocess, tempfile
from pathlib import Path
import unittest


class ExamineMappingTests(unittest.TestCase):
    def test_shared_mapping_and_local_only_probes(self):
        root=Path(__file__).resolve().parents[2]
        source=(root/'cmd/examine.sh').read_text().split('# helper functions\n',1)[1]
        # Keep real mapping/query helpers and rendering; supply deterministic hardware probe results.
        a=source.index('local_probe() {');b=source.index('\n# CPU model',a)
        source=source[:a]+'''local_probe() {
            [[ "$local_server" == true ]] || return 0
            echo "$*" >> "$PROBE_LOG"
            case "$1" in
              */cmdb_get_model.sh) echo TestCPU ;;
              */cmdb_get_cpu.sh) if [[ $# == 1 ]]; then echo 2; else echo 0; fi ;;
              */cmdb_get_memory.sh) echo 1GB ;;
              ifconfig) printf 'inet 10.0.0.3 netmask 255.255.255.0\\n        ether aa:bb\\n' ;;
              lspci) printf '0000:03:00.0 TestVendor GPU3\\n0000:07:00.0 TestVendor GPU7\\n0000:09:00.0 TestVendor ACCEL9\\n' ;;
              get_connection_name) echo eth3 ;;
            esac
        }
        ''' + source[b:]
        with tempfile.TemporaryDirectory() as tmp:
         t=Path(tmp); (t/'yaml.py').write_text('import json\nclass YAMLError(Exception): pass\ndef safe_load(s): return json.loads(s.read() if hasattr(s,"read") else s)\n')
         # Storage probing remains local; replace only this hardware helper in the harness.
         source=source.replace('$("$ODEV_PATH/src/cmdb_get_storage.sh" "$STORAGE_UNIT")','$(echo 1TB)').replace('$("$ODEV_PATH/src/cmdb_get_storage.sh" "$STORAGE_UNIT" "$i")','$(echo 1TB)')
         fixture={'devices':{'cpu':{'model':'TestCPU','count':2,'memory':'1GB','storage':'1TB','numa':[{'id':0,'list':'0','memory':'1GB','storage':'1TB','endata':[3,7],'gpu':[7,3],'accel':[9]},{'id':2,'list':'1','memory':'1GB','storage':'1TB','endata':[7],'gpu':[3]}]},'endata':[{'id':n,'model':f'NIC{n}','ports':1,'uplinks':[{'id':0,'name':f'eth{n}','mac':'aa:bb','ip_address':'10.0.0.3','ip_mask':24}]} for n in [7,3]],'gpu':[{'id':n,'model':f'GPU{n}','vendor':'TestVendor','bdf':f'0000:0{n}:00.0'} for n in [3,7]],'accel':[{'id':9,'model':'ACCEL9','vendor':'TestVendor','bdf':'0000:09:00.0','ports':1,'uplinks':[{'id':0,'name':'eth3','mac':'aa:bb','ip_address':'10.0.0.3','ip_mask':24}]}]}}
         for name in ['local','remote']: (t/f'{name}.yml').write_text(json.dumps(fixture))
         for name in ['local','remote']:
          pre='''ODEV_PATH="$TEST_REPO"
        CMDB_PATH="$TEST_TMP"
        TMP_PATH="$TEST_TMP"
        local_hostname=local
        hostname="$TEST_HOST"
        bold=''; normal=''; italic=''
        COLOR_NIC=''; COLOR_NVIDIA=''; COLOR_XILINX=''
        STRING_NICS=endata; STRING_GPUS=gpu; STRING_ACCEL=accel
        STORAGE_UNIT=auto
        '''
          r=subprocess.run(['bash','-c',pre+source],capture_output=True,text=True,env={**os.environ,'PYTHONPATH':tmp,'TEST_REPO':str(root),'TEST_TMP':tmp,'TEST_HOST':name,'PROBE_LOG':str(t/'probes')})
          assert r.returncode==0,(name,r.stderr)
          assert 'NUMA 2' in r.stdout,(name,r.stdout)
          assert all(model in r.stdout for model in ['NIC3','NIC7','GPU3','GPU7','ACCEL9']),(name,r.stdout,r.stderr)
          rows=[line for line in r.stdout.splitlines() if line.startswith('|') and ':' in line]
          assert any(line.split(':')[0].strip('| ').strip()=='0' and 'NIC3' in line for line in rows),(name,rows)
          assert any(line.split(':')[0].strip('| ').strip()=='0' and 'GPU7' in line for line in rows),(name,rows)
          assert any(line.split(':')[0].strip('| ').strip()=='1' and 'GPU3' in line for line in rows),(name,rows)
          if name=='local':
           assert (t/'probes').exists()
           (t/'probes').unlink()
          else: assert not (t/'probes').exists()


if __name__ == "__main__":
    unittest.main()
