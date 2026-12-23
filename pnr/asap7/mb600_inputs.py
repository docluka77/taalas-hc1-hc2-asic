from pathlib import Path
import re
raw=Path("raw.v").read_text()
# Insert real buffers on primary inputs. Never adjust SDC to emulate this delay.
cut=re.search(r"(?m)^  [A-Z][A-Za-z_0-9]+ ",raw).start()
header,body=raw[:cut],raw[cut:]
cells=[]
def buffer(name,source,size):
    cells.extend([f"  wire {name};",f"  BUFx{size}_ASAP7_75t_R pad_{name} (.A({source}), .Y({name}));"])
    return name
rst=buffer("reset_a","rst_n_i",2)
rst=buffer("reset_b",rst,2)
rst=buffer("reset_c",rst,4)
body=body.replace("(rst_n_i)",f"({rst})")
for port in ("start_i","checkerboard_i"):
    a=buffer(port+"_a",port,2)
    b=buffer(port+"_b",a,2)
    body=body.replace("("+port+")","("+b+")")
for i in range(12):
    name=f"max_addr_i[{i}]"
    a=buffer(f"max_{i}_a",name,2)
    b=buffer(f"max_{i}_b",a,2)
    body=body.replace("("+name+")","("+b+")")
assert "(rst_n_i)" not in body and "(max_addr_i[" not in body
Path("mapped.v").write_text(header+"\n".join(cells)+"\n"+body)
