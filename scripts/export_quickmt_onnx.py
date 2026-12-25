#!/usr/bin/env python3
"""Export QuickMT (EOLE Transformer) models to INT8 ONNX with KV cache for ScreenTranslate.

Produces the exact 3-session ONNX layout ScreenTranslate's OnnxTranslationService uses:
  - encoder_model_quantized.onnx
  - decoder_model_quantized.onnx
  - decoder_with_past_model_quantized.onnx
  - source.spm
  - vocab.json          (source piece -> id)
  - target_vocab.json   (target piece -> id)
  - config.json         (decoder_start_token_id, special token ids, flags)

Example:
  python scripts/export_quickmt_onnx.py \
    --input-dir /tmp/st-quickmt-export/hf/quickmt-en-th \
    --output-dir /workspace/handoffs/screentranslate-quickmt-th/models/quickmt-en-th
"""

import argparse
import json
import math
import os
import shutil
from pathlib import Path
from typing import Dict, List, Tuple

import numpy as np
import onnx
import torch
import torch.nn as nn
import torch.nn.functional as F
from onnxruntime.quantization import QuantType, quantize_dynamic
from safetensors import safe_open


class EoleMultiHeadAttention(nn.Module):
    def __init__(self, hidden_size: int, num_heads: int, add_qkvbias: bool = False):
        super().__init__()
        self.hidden_size = hidden_size
        self.num_heads = num_heads
        self.head_dim = hidden_size // num_heads
        self.scale = 1.0 / math.sqrt(self.head_dim)
        self.linear_query = nn.Linear(hidden_size, hidden_size, bias=add_qkvbias)
        self.linear_keys = nn.Linear(hidden_size, hidden_size, bias=add_qkvbias)
        self.linear_values = nn.Linear(hidden_size, hidden_size, bias=add_qkvbias)
        self.final_linear = nn.Linear(hidden_size, hidden_size, bias=add_qkvbias)

    def _shape(self, x: torch.Tensor) -> torch.Tensor:
        # [B, T, D] -> [B, H, T, Dh]
        b, t, _ = x.shape
        return x.view(b, t, self.num_heads, self.head_dim).transpose(1, 2)

    def forward_self(
        self,
        x: torch.Tensor,
        attn_mask: torch.Tensor | None = None,
        past_k: torch.Tensor | None = None,
        past_v: torch.Tensor | None = None,
    ) -> Tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
        q = self._shape(self.linear_query(x))
        k = self._shape(self.linear_keys(x))
        v = self._shape(self.linear_values(x))
        if past_k is not None and past_v is not None:
            k = torch.cat([past_k, k], dim=2)
            v = torch.cat([past_v, v], dim=2)
        scores = torch.matmul(q, k.transpose(-2, -1)) * self.scale
        if attn_mask is not None:
            scores = scores + attn_mask
        probs = F.softmax(scores, dim=-1)
        ctx = torch.matmul(probs, v)
        b, _, t, _ = ctx.shape
        ctx = ctx.transpose(1, 2).contiguous().view(b, t, self.hidden_size)
        return self.final_linear(ctx), k, v

    def forward_cross(
        self,
        x: torch.Tensor,
        enc_out: torch.Tensor | None = None,
        enc_attn_mask: torch.Tensor | None = None,
        past_k: torch.Tensor | None = None,
        past_v: torch.Tensor | None = None,
    ) -> Tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
        q = self._shape(self.linear_query(x))
        if past_k is not None and past_v is not None:
            k, v = past_k, past_v
        else:
            assert enc_out is not None
            k = self._shape(self.linear_keys(enc_out))
            v = self._shape(self.linear_values(enc_out))
        scores = torch.matmul(q, k.transpose(-2, -1)) * self.scale
        if enc_attn_mask is not None:
            scores = scores + enc_attn_mask
        probs = F.softmax(scores, dim=-1)
        ctx = torch.matmul(probs, v)
        b, _, t, _ = ctx.shape
        ctx = ctx.transpose(1, 2).contiguous().view(b, t, self.hidden_size)
        return self.final_linear(ctx), k, v


class EoleMLP(nn.Module):
    def __init__(self, hidden_size: int, ffn_size: int, activation: str, add_ffnbias: bool):
        super().__init__()
        self.gate_up_proj = nn.Linear(hidden_size, ffn_size, bias=add_ffnbias)
        self.down_proj = nn.Linear(ffn_size, hidden_size, bias=add_ffnbias)
        self.activation = activation

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        h = self.gate_up_proj(x)
        if self.activation == "gelu":
            h = F.gelu(h)
        else:
            h = F.relu(h)
        return self.down_proj(h)


class EoleEncoderLayer(nn.Module):
    def __init__(self, hidden_size: int, num_heads: int, ffn_size: int, norm_eps: float, activation: str, add_qkvbias: bool, add_ffnbias: bool):
        super().__init__()
        self.input_layernorm = nn.LayerNorm(hidden_size, eps=norm_eps)
        self.self_attn = EoleMultiHeadAttention(hidden_size, num_heads, add_qkvbias=add_qkvbias)
        self.post_attention_layernorm = nn.LayerNorm(hidden_size, eps=norm_eps)
        self.mlp = EoleMLP(hidden_size, ffn_size, activation=activation, add_ffnbias=add_ffnbias)

    def forward(self, x: torch.Tensor, attn_mask: torch.Tensor) -> torch.Tensor:
        h, _, _ = self.self_attn.forward_self(self.input_layernorm(x), attn_mask=attn_mask)
        x = x + h
        x = x + self.mlp(self.post_attention_layernorm(x))
        return x


class EoleDecoderLayer(nn.Module):
    def __init__(self, hidden_size: int, num_heads: int, ffn_size: int, norm_eps: float, activation: str, add_qkvbias: bool, add_ffnbias: bool):
        super().__init__()
        self.input_layernorm = nn.LayerNorm(hidden_size, eps=norm_eps)
        self.self_attn = EoleMultiHeadAttention(hidden_size, num_heads, add_qkvbias=add_qkvbias)
        self.precontext_layernorm = nn.LayerNorm(hidden_size, eps=norm_eps)
        self.context_attn = EoleMultiHeadAttention(hidden_size, num_heads, add_qkvbias=add_qkvbias)
        self.post_attention_layernorm = nn.LayerNorm(hidden_size, eps=norm_eps)
        self.mlp = EoleMLP(hidden_size, ffn_size, activation=activation, add_ffnbias=add_ffnbias)

    def forward_step(
        self,
        x: torch.Tensor,
        enc_out: torch.Tensor | None,
        enc_attn_mask: torch.Tensor,
        past_self_k: torch.Tensor | None = None,
        past_self_v: torch.Tensor | None = None,
        past_enc_k: torch.Tensor | None = None,
        past_enc_v: torch.Tensor | None = None,
    ) -> Tuple[torch.Tensor, torch.Tensor, torch.Tensor, torch.Tensor, torch.Tensor]:
        # Single-token step (T=1), so causal mask is not needed (attends to all past + current).
        h, present_self_k, present_self_v = self.self_attn.forward_self(
            self.input_layernorm(x), attn_mask=None, past_k=past_self_k, past_v=past_self_v
        )
        x = x + h
        h_ctx, present_enc_k, present_enc_v = self.context_attn.forward_cross(
            self.precontext_layernorm(x),
            enc_out=enc_out,
            enc_attn_mask=enc_attn_mask,
            past_k=past_enc_k,
            past_v=past_enc_v,
        )
        x = x + h_ctx
        x = x + self.mlp(self.post_attention_layernorm(x))
        return x, present_self_k, present_self_v, present_enc_k, present_enc_v


class QuickMtEncoder(nn.Module):
    def __init__(self, src_vocab_size: int, hidden_size: int, num_layers: int, num_heads: int, ffn_size: int, norm_eps: float, activation: str, add_qkvbias: bool, add_ffnbias: bool, max_pos: int = 512):
        super().__init__()
        self.emb_scale = math.sqrt(hidden_size)
        self.embeddings = nn.Embedding(src_vocab_size, hidden_size)
        self.register_buffer("pe", torch.zeros(max_pos, hidden_size))
        self.transformer_layers = nn.ModuleList([
            EoleEncoderLayer(hidden_size, num_heads, ffn_size, norm_eps, activation, add_qkvbias, add_ffnbias)
            for _ in range(num_layers)
        ])
        self.layer_norm = nn.LayerNorm(hidden_size, eps=norm_eps)

    def forward(self, input_ids: torch.Tensor, attention_mask: torch.Tensor) -> torch.Tensor:
        seq_len = input_ids.shape[1]
        x = self.embeddings(input_ids) * self.emb_scale + self.pe[:seq_len].unsqueeze(0)
        # attention_mask: [B, S] with 1=keep, 0=pad -> additive mask [B, 1, 1, S]
        ext_mask = (1.0 - attention_mask.to(torch.float32)) * -1e9
        ext_mask = ext_mask.unsqueeze(1).unsqueeze(2)
        for layer in self.transformer_layers:
            x = layer(x, ext_mask)
        return self.layer_norm(x)


class QuickMtDecoderFirstStep(nn.Module):
    def __init__(self, tgt_vocab_size: int, hidden_size: int, num_layers: int, num_heads: int, ffn_size: int, norm_eps: float, activation: str, add_qkvbias: bool, add_ffnbias: bool, max_pos: int = 512):
        super().__init__()
        self.emb_scale = math.sqrt(hidden_size)
        self.embeddings = nn.Embedding(tgt_vocab_size, hidden_size)
        self.register_buffer("pe", torch.zeros(max_pos, hidden_size))
        self.transformer_layers = nn.ModuleList([
            EoleDecoderLayer(hidden_size, num_heads, ffn_size, norm_eps, activation, add_qkvbias, add_ffnbias)
            for _ in range(num_layers)
        ])
        self.layer_norm = nn.LayerNorm(hidden_size, eps=norm_eps)
        self.generator = nn.Linear(hidden_size, tgt_vocab_size, bias=True)

    def forward(
        self,
        input_ids: torch.Tensor,
        encoder_hidden_states: torch.Tensor,
        encoder_attention_mask: torch.Tensor,
    ):
        # Step 0: position index 0
        x = self.embeddings(input_ids) * self.emb_scale + self.pe[0:1].unsqueeze(0)
        ext_mask = (1.0 - encoder_attention_mask.to(torch.float32)) * -1e9
        ext_mask = ext_mask.unsqueeze(1).unsqueeze(2)
        presents = []
        for layer in self.transformer_layers:
            x, dk, dv, ek, ev = layer.forward_step(x, encoder_hidden_states, ext_mask)
            presents.extend([dk, dv, ek, ev])
        x = self.layer_norm(x)
        logits = self.generator(x)
        return (logits, *presents)


class QuickMtDecoderWithPast(nn.Module):
    def __init__(self, dec: QuickMtDecoderFirstStep):
        super().__init__()
        self.emb_scale = dec.emb_scale
        self.embeddings = dec.embeddings
        self.register_buffer("pe", dec.pe)
        self.transformer_layers = dec.transformer_layers
        self.layer_norm = dec.layer_norm
        self.generator = dec.generator

    def forward(
        self,
        input_ids: torch.Tensor,
        encoder_attention_mask: torch.Tensor,
        *past_key_values: torch.Tensor,
    ):
        # past_key_values layout per layer: (dec_k, dec_v, enc_k, enc_v)
        # Current position = past_len = past_dec_k.shape[2]
        past_len = past_key_values[0].shape[2]
        pos_emb = self.pe[past_len : past_len + 1].unsqueeze(0)
        x = self.embeddings(input_ids) * self.emb_scale + pos_emb
        ext_mask = (1.0 - encoder_attention_mask.to(torch.float32)) * -1e9
        ext_mask = ext_mask.unsqueeze(1).unsqueeze(2)
        presents = []
        for i, layer in enumerate(self.transformer_layers):
            dk_in, dv_in, ek_in, ev_in = past_key_values[4 * i : 4 * i + 4]
            x, dk, dv, _, _ = layer.forward_step(
                x, None, ext_mask,
                past_self_k=dk_in, past_self_v=dv_in,
                past_enc_k=ek_in, past_enc_v=ev_in,
            )
            presents.extend([dk, dv])
        x = self.layer_norm(x)
        logits = self.generator(x)
        return (logits, *presents)


def load_eole_weights(input_dir: Path, activation_override: str | None = None):
    eole_cfg = json.loads((input_dir / "eole-model" / "config.json").read_text())
    mcfg = eole_cfg["model"]
    hidden_size = int(mcfg["hidden_size"])
    heads = int(mcfg["heads"])
    ffn_size = int(mcfg["transformer_ff"])
    enc_layers = int(mcfg["encoder"]["layers"])
    dec_layers = int(mcfg["decoder"]["layers"])
    norm_eps = float(mcfg.get("norm_eps", 1e-6))
    activation = activation_override or mcfg.get("mlp_activation_fn", "relu")
    add_qkvbias = bool(mcfg.get("add_qkvbias", False))
    add_ffnbias = bool(mcfg.get("add_ffnbias", False))
    share_decoder_embeddings = bool(mcfg.get("share_decoder_embeddings", False))

    src_vocab = json.loads((input_dir / "source_vocabulary.json").read_text())
    tgt_vocab = json.loads((input_dir / "target_vocabulary.json").read_text())

    st_path = input_dir / "eole-model" / "model.00.safetensors"
    tensors: Dict[str, torch.Tensor] = {}
    with safe_open(str(st_path), framework="pt") as f:
        for k in f.keys():
            tensors[k] = f.get_tensor(k).float()

    # Auto-detect bias presence directly from safetensors in case config omits defaults
    add_ffnbias = "encoder.transformer_layers.0.mlp.gate_up_proj.bias" in tensors
    add_qkvbias = "encoder.transformer_layers.0.self_attn.linear_query.bias" in tensors

    max_pos = 512
    encoder = QuickMtEncoder(
        len(src_vocab), hidden_size, enc_layers, heads, ffn_size, norm_eps, activation, add_qkvbias, add_ffnbias, max_pos=max_pos
    )
    decoder = QuickMtDecoderFirstStep(
        len(tgt_vocab), hidden_size, dec_layers, heads, ffn_size, norm_eps, activation, add_qkvbias, add_ffnbias, max_pos=max_pos
    )

    enc_sd = {}
    enc_sd["embeddings.weight"] = tensors["src_emb.embeddings.weight"]
    enc_sd["pe"] = tensors["src_emb.pe.pe"][:max_pos, 0, :]
    for k, v in tensors.items():
        if k.startswith("encoder."):
            enc_sd[k[len("encoder."):]] = v
    encoder.load_state_dict(enc_sd, strict=True)
    encoder.eval()

    dec_sd = {}
    dec_sd["embeddings.weight"] = tensors["tgt_emb.embeddings.weight"]
    dec_sd["pe"] = tensors["tgt_emb.pe.pe"][:max_pos, 0, :]
    for k, v in tensors.items():
        if k.startswith("decoder."):
            dec_sd[k[len("decoder."):]] = v
    dec_sd["generator.weight"] = (
        tensors["tgt_emb.embeddings.weight"] if share_decoder_embeddings or "generator.weight" not in tensors
        else tensors["generator.weight"]
    )
    dec_sd["generator.bias"] = tensors["generator.bias"]
    decoder.load_state_dict(dec_sd, strict=True)
    decoder.eval()

    decoder_with_past = QuickMtDecoderWithPast(decoder)
    decoder_with_past.eval()

    meta = {
        "hidden_size": hidden_size,
        "heads": heads,
        "head_dim": hidden_size // heads,
        "enc_layers": enc_layers,
        "dec_layers": dec_layers,
        "activation": activation,
        "src_vocab": src_vocab,
        "tgt_vocab": tgt_vocab,
    }
    return encoder, decoder, decoder_with_past, meta


def export_model(input_dir: Path, output_dir: Path, activation_override: str | None = None, opset: int = 17):
    output_dir.mkdir(parents=True, exist_ok=True)
    work_dir = output_dir / "_fp32_tmp"
    work_dir.mkdir(parents=True, exist_ok=True)

    encoder, decoder, decoder_with_past, meta = load_eole_weights(input_dir, activation_override=activation_override)
    H = meta["heads"]
    Dh = meta["head_dim"]
    D = meta["hidden_size"]
    L = meta["dec_layers"]

    print(f"Loaded {input_dir.name}: enc={meta['enc_layers']}L dec={L}L D={D} H={H} act={meta['activation']}")

    # 1. Export encoder
    enc_fp32 = work_dir / "encoder_model.onnx"
    dummy_src = torch.tensor([[5, 6, 7, 8, 9]], dtype=torch.long)
    dummy_mask = torch.ones_like(dummy_src)
    with torch.no_grad():
        torch.onnx.export(
            encoder,
            (dummy_src, dummy_mask),
            str(enc_fp32),
            input_names=["input_ids", "attention_mask"],
            output_names=["last_hidden_state"],
            dynamic_axes={
                "input_ids": {0: "batch", 1: "src_len"},
                "attention_mask": {0: "batch", 1: "src_len"},
                "last_hidden_state": {0: "batch", 1: "src_len"},
            },
            opset_version=opset,
            dynamo=False,
        )

    # 2. Export first-step decoder
    dec_fp32 = work_dir / "decoder_model.onnx"
    dummy_dec_in = torch.tensor([[2]], dtype=torch.long)
    dummy_enc_hidden = torch.randn(1, 5, D, dtype=torch.float32)
    dec_out_names = ["logits"]
    dec_dyn = {
        "input_ids": {0: "batch"},
        "encoder_hidden_states": {0: "batch", 1: "src_len"},
        "encoder_attention_mask": {0: "batch", 1: "src_len"},
        "logits": {0: "batch"},
    }
    for i in range(L):
        for kind, seq_dim in [("decoder.key", "tgt_len"), ("decoder.value", "tgt_len"), ("encoder.key", "src_len"), ("encoder.value", "src_len")]:
            name = f"present.{i}.{kind}"
            dec_out_names.append(name)
            dec_dyn[name] = {0: "batch", 2: seq_dim}
    with torch.no_grad():
        torch.onnx.export(
            decoder,
            (dummy_dec_in, dummy_enc_hidden, dummy_mask),
            str(dec_fp32),
            input_names=["input_ids", "encoder_hidden_states", "encoder_attention_mask"],
            output_names=dec_out_names,
            dynamic_axes=dec_dyn,
            opset_version=opset,
            dynamo=False,
        )

    # 3. Export decoder_with_past
    dwp_fp32 = work_dir / "decoder_with_past_model.onnx"
    dwp_in_names = ["input_ids", "encoder_attention_mask"]
    dwp_out_names = ["logits"]
    dwp_dyn = {
        "input_ids": {0: "batch"},
        "encoder_attention_mask": {0: "batch", 1: "src_len"},
        "logits": {0: "batch"},
    }
    dummy_past = []
    for i in range(L):
        for kind, shape, seq_dim in [
            ("decoder.key", (1, H, 3, Dh), "past_len"),
            ("decoder.value", (1, H, 3, Dh), "past_len"),
            ("encoder.key", (1, H, 5, Dh), "src_len"),
            ("encoder.value", (1, H, 5, Dh), "src_len"),
        ]:
            in_name = f"past_key_values.{i}.{kind}"
            dwp_in_names.append(in_name)
            dwp_dyn[in_name] = {0: "batch", 2: seq_dim}
            dummy_past.append(torch.randn(*shape, dtype=torch.float32))
        for kind in ("decoder.key", "decoder.value"):
            out_name = f"present.{i}.{kind}"
            dwp_out_names.append(out_name)
            dwp_dyn[out_name] = {0: "batch", 2: "total_len"}
    with torch.no_grad():
        torch.onnx.export(
            decoder_with_past,
            (dummy_dec_in, dummy_mask, *dummy_past),
            str(dwp_fp32),
            input_names=dwp_in_names,
            output_names=dwp_out_names,
            dynamic_axes=dwp_dyn,
            opset_version=opset,
            dynamo=False,
        )

    # 4. Quantize all 3 models to dynamic INT8 (QUInt8 weights for CPU/XNNPACK)
    for stem in ("encoder_model", "decoder_model", "decoder_with_past_model"):
        src_onnx = work_dir / f"{stem}.onnx"
        dst_onnx = output_dir / f"{stem}_quantized.onnx"
        # Ensure single-file self-contained model before quantization
        quantize_dynamic(
            model_input=str(src_onnx),
            model_output=str(dst_onnx),
            weight_type=QuantType.QUInt8,
        )
        size_mb = dst_onnx.stat().st_size / (1024 * 1024)
        print(f"  Quantized {dst_onnx.name}: {size_mb:.1f} MB")

    # 5. Copy tokenizer & write vocab maps + runtime config.json
    shutil.copy2(input_dir / "src.spm.model", output_dir / "source.spm")
    src_vocab_map = {piece: idx for idx, piece in enumerate(meta["src_vocab"])}
    tgt_vocab_map = {piece: idx for idx, piece in enumerate(meta["tgt_vocab"])}
    (output_dir / "vocab.json").write_text(json.dumps(src_vocab_map, ensure_ascii=False), encoding="utf-8")
    (output_dir / "target_vocab.json").write_text(json.dumps(tgt_vocab_map, ensure_ascii=False), encoding="utf-8")

    # Verify special token IDs from vocab
    unk_id = src_vocab_map.get("<unk>", 0)
    pad_id = src_vocab_map.get("<blank>", 1)
    bos_id = tgt_vocab_map.get("<s>", 2)
    eos_id = tgt_vocab_map.get("</s>", 3)
    runtime_cfg = {
        "architecture": "quickmt-eole-transformer",
        "decoder_start_token_id": bos_id,
        "bos_token_id": bos_id,
        "eos_token_id": eos_id,
        "pad_token_id": pad_id,
        "unk_token_id": unk_id,
        "add_source_eos": False,
        "moses_tokenize": False,
        "min_new_tokens_fraction": 0.0,
        "repetition_penalty": 1.0,
        "separate_target_vocab": True,
        "license": "CC-BY-4.0",
    }
    (output_dir / "config.json").write_text(json.dumps(runtime_cfg, indent=2) + "\n", encoding="utf-8")

    shutil.rmtree(work_dir)
    total_mb = sum(f.stat().st_size for f in output_dir.iterdir() if f.is_file()) / (1024 * 1024)
    print(f"Done {output_dir.name}: total {total_mb:.1f} MB")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--input-dir", required=True, type=Path)
    ap.add_argument("--output-dir", required=True, type=Path)
    ap.add_argument("--activation", default=None, choices=["relu", "gelu"])
    args = ap.parse_args()
    export_model(args.input_dir, args.output_dir, activation_override=args.activation)


if __name__ == "__main__":
    main()
