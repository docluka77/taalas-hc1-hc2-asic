"""Replay the first differing answer on its common prefix with selective weight quantization."""
import argparse
import json
from pathlib import Path

import numpy as np

from check import require
from prepare import assets, load, requests, CHECKPOINT_SHA, TOKENIZER_SHA
from reference import checkpoint, weights, Float, Fixed


def dequant(x,bits=8):
    q,s=weights(x,bits)
    return (q*s[:,None]/2**24).astype(np.float32)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('build',type=Path)
    root=parser.parse_args().build
    receipt=json.loads((root/'verified.json').read_text())
    _,tok=load()
    cases,sha=requests(tok)
    require((receipt['checkpoint'],receipt['tokenizer'],receipt['corpus'])==
            (CHECKPOINT_SHA,TOKENIZER_SHA,sha),'input provenance')
    p=checkpoint(assets()/'stories260K.bin')
    matrices=('q','k','v','o','gate','up','down')
    approx={k:np.stack([dequant(layer) for layer in p[k]]) for k in matrices}
    bits=receipt.get('hardware',{}).get('head_bits',8)
    head=dequant(p['emb'],bits)
    results=[]
    row=next(r for r in receipt['results'] if r['case']=='greedy')
    for spec,run in zip(cases['greedy'],row['requests']):
        split=run['first_difference']
        if not split:
            continue
        a,b=split['rtl_winner'],split['fp32_winner']
        history=spec['ids']+run['rtl_ids'][:run['common_prefix']]
        require(len(history)==split['position']+1,'wrong common prefix')
        variants={}
        def save(name,logits):
            variants[name]=dict(winner=int(logits.argmax()),margin_a_minus_b=float(logits[a]-logits[b]))
        for quant in (False,True):
            model=Float(dict(p,**approx) if quant else p)
            for token in history:
                stages,logits=model.step(token)
            save('blocks_only' if quant else 'fp32',logits)
            save('all_matrix_weights' if quant else 'head_only',head@stages[5,13])
        # Hold the complete fixed decoder history constant, change only the final projection.
        model=Fixed(p,bits)
        for token in history:
            stages,logits=model.step(token)
        save('fixed_blocks_float_head',p['emb']@(stages[5,13]/65536.))
        save('fixed',logits/65536.)
        require(variants['fixed']['winner']==a and variants['fp32']['winner']==b and
                variants['fixed']['margin_a_minus_b']==split['rtl_margin'] and
                variants['fp32']['margin_a_minus_b']==-split['fp32_margin'],'replay mismatch')
        results.append(dict(request=run['name'],position=split['position'],a=a,b=b,
                            pieces=[tok.id_to_piece(a),tok.id_to_piece(b)],variants=variants))
    text=json.dumps(results,indent=2,allow_nan=False)+'\n'
    (root/'divergence.json').write_text(text)
    print(text,end='')


if __name__=='__main__':
    main()
