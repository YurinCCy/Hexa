"""Export the pinned MolParser-Mobile V2 weights for Hexa's Android preview."""

import argparse
import hashlib
import json
from pathlib import Path

import timm
import torch
from safetensors.torch import load_file
from torch import nn
from torch.nn import functional as F


REVISION = '11d114da4b66d1a98843f94dd4e9b208ea10645d'
WEIGHT_SHA256 = '2204a871f7975780ead6eee8ac354de11f859c4eccc8863c3462e6f9eb110f02'
TOKENIZER_SHA256 = '889fcbf784f1ea9eaef57f32758c972a4bebcaeab3bb2b57c2226e58c161ff83'
DECODER = 'decoder.model.decoder.'
ENCODER = 'encoder.timm_model.'
MODEL = 'vit_tiny_r_s16_p8_384.augreg_in21k_ft_in1k'
LAYERS = 6
HEADS = 4
HIDDEN = 192
HEAD_SIZE = HIDDEN // HEADS


def split_heads(value):
    return value.reshape(1, -1, HEADS, HEAD_SIZE).transpose(1, 2)


def attention(query, key, value):
    weights = (query * HEAD_SIZE ** -0.5) @ key.transpose(-2, -1)
    return (weights.softmax(dim=-1) @ value).transpose(1, 2).reshape(1, -1, HIDDEN)


def load_linear(weights, prefix):
    weight = weights[prefix + '.weight']
    layer = nn.Linear(weight.shape[1], weight.shape[0])
    layer.weight.data.copy_(weight)
    layer.bias.data.copy_(weights[prefix + '.bias'])
    return layer


def load_norm(weights, prefix):
    layer = nn.LayerNorm(HIDDEN)
    layer.weight.data.copy_(weights[prefix + '.weight'])
    layer.bias.data.copy_(weights[prefix + '.bias'])
    return layer


class Encoder(nn.Module):
    def __init__(self, weights):
        super().__init__()
        timm.layers.set_fused_attn(False)
        self.vision = timm.create_model(
            MODEL, pretrained=False, features_only=True,
            num_classes=0, global_pool='', img_size=384,
        )
        vision_weights = {key[len(ENCODER):]: value for key, value in weights.items()
                          if key.startswith(ENCODER)}
        self.vision.load_state_dict(vision_weights)
        self.cross_projections = nn.ModuleList(
            load_linear(weights, f'{DECODER}layers.{index}.encoder_attn.{part}_proj')
            for index in range(LAYERS) for part in ('k', 'v')
        )

    def forward(self, image):
        features = self.vision(image)[-1].flatten(2).transpose(1, 2)
        return torch.stack([split_heads(project(features)) for project in self.cross_projections])


class DecoderLayer(nn.Module):
    def __init__(self, weights, index):
        super().__init__()
        prefix = f'{DECODER}layers.{index}.'
        self.query = load_linear(weights, prefix + 'self_attn.q_proj')
        self.key = load_linear(weights, prefix + 'self_attn.k_proj')
        self.value = load_linear(weights, prefix + 'self_attn.v_proj')
        self.self_out = load_linear(weights, prefix + 'self_attn.out_proj')
        self.self_norm = load_norm(weights, prefix + 'self_attn_layer_norm')
        self.cross_query = load_linear(weights, prefix + 'encoder_attn.q_proj')
        self.cross_out = load_linear(weights, prefix + 'encoder_attn.out_proj')
        self.cross_norm = load_norm(weights, prefix + 'encoder_attn_layer_norm')
        self.dense_in = load_linear(weights, prefix + 'fc1')
        self.dense_out = load_linear(weights, prefix + 'fc2')
        self.final_norm = load_norm(weights, prefix + 'final_layer_norm')

    def forward(self, value, past_key, past_value, cross_key, cross_value):
        key = torch.cat((past_key, split_heads(self.key(value))), dim=2)
        cached_value = torch.cat((past_value, split_heads(self.value(value))), dim=2)
        current = attention(split_heads(self.query(value)), key, cached_value)
        value = self.self_norm(value + self.self_out(current))
        current = attention(split_heads(self.cross_query(value)), cross_key, cross_value)
        value = self.cross_norm(value + self.cross_out(current))
        return self.final_norm(value + self.dense_out(F.gelu(self.dense_in(value)))), key, cached_value


class DecoderStep(nn.Module):
    def __init__(self, weights):
        super().__init__()
        self.tokens = nn.Embedding.from_pretrained(weights[DECODER + 'embed_tokens.weight'].float())
        self.positions = nn.Embedding.from_pretrained(weights[DECODER + 'embed_positions.weight'].float())
        self.embedding_norm = load_norm(weights, DECODER + 'layernorm_embedding')
        self.layers = nn.ModuleList(DecoderLayer(weights, index) for index in range(LAYERS))

    def forward(self, token, past, cross):
        # BART learned positions use offset two. The cache grows by one token.
        value = self.embedding_norm(self.tokens(token) + self.positions.weight[past.shape[3] + 2])
        present = []
        for index, layer in enumerate(self.layers):
            key = index * 2
            value, new_key, new_value = layer(value, past[key], past[key + 1], cross[key], cross[key + 1])
            present.extend((new_key, new_value))
        return F.linear(value[:, 0, :], self.tokens.weight), torch.stack(present)


def export(source, destination):
    path = source / 'model.safetensors'
    if hashlib.sha256(path.read_bytes()).hexdigest() != WEIGHT_SHA256:
        raise ValueError('Use the pinned MolParser-Mobile V2 checkpoint; SHA-256 differs.')
    tokenizer_data = (source / 'tokenizer_config.json').read_bytes()
    if hashlib.sha256(tokenizer_data).hexdigest() != TOKENIZER_SHA256:
        raise ValueError('Use the tokenizer from the pinned model revision; SHA-256 differs.')
    tokenizer = json.loads(tokenizer_data)
    special = tokenizer['special_tokens']
    tokens = list(dict.fromkeys([
        special['cls_token'], special['pad_token'], special['sep_token'], special['unk_token'],
        *tokenizer['vocab_list'], *tokenizer['additional_special_tokens'],
    ]))
    if len(tokens) != 414 or tokens[:4] != ['[CLS]', '[PAD]', '[SEP]', '[UNK]']:
        raise ValueError('Unexpected vocabulary for the pinned checkpoint.')

    torch.set_num_threads(2)
    weights = load_file(path)
    encoder = Encoder(weights).eval()
    decoder = DecoderStep(weights).eval()
    destination.mkdir(parents=True, exist_ok=True)
    with torch.inference_mode():
        image = torch.zeros(1, 3, 384, 384)
        cross = encoder(image)
        assert cross.shape == (12, 1, 4, 144, 48)
        torch.onnx.export(
            encoder, (image,), str(destination / 'encoder.onnx'),
            input_names=['image'], output_names=['cross'], opset_version=17,
        )
        torch.onnx.export(
            decoder, (torch.zeros((1, 1), dtype=torch.long), torch.zeros(12, 1, 4, 1, 48), cross),
            str(destination / 'decoder.onnx'), input_names=['token', 'past', 'cross'],
            output_names=['logits', 'present'], opset_version=17,
            dynamic_axes={'past': {3: 'past_length'}, 'present': {3: 'present_length'}},
        )
    (destination / 'tokens.json').write_text(json.dumps(tokens, ensure_ascii=False), encoding='utf-8')
    (destination / 'NOTICE.txt').write_text(
        'MolParser-Mobile V2 weights by the UniParser Team.\n'
        f'https://huggingface.co/UniParser/MolParser-Mobile-V2/tree/{REVISION}\n'
        'Weights and these ONNX conversions: CC BY-NC-SA 4.0.\n'
        'https://creativecommons.org/licenses/by-nc-sa/4.0/\n'
        'Hexa re-encoded the weights as float32 ONNX and split the model into '
        'an image encoder and a cached autoregressive decoder.\n'
        f'Original checkpoint SHA-256: {WEIGHT_SHA256}\n', encoding='utf-8',
    )


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('checkpoint', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    export(args.checkpoint, args.destination)
