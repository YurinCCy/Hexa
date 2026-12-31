import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const endpoint = 'https://api.deepseek.com/chat/completions';
const proModel = 'deepseek-v4-pro';
const flashPrice = [0.3, 1.2];
const proPrice = [1.32, 3.96];
const maxBudget = 32_768;
const tutor = `用中文解答有机化学题。保留题面的结构、试剂、溶剂、温度、当量、立体信息及原料限制。缺失条件若会改变结果，分情况说明。按题型核对成键位置、碳骨架、选择性、竞争反应及后处理。机理写清电子箭头起点、终点及电荷变化。合成逐步追踪碳源和中间体。每小问保留编号，先给结论，再给必要依据。不确定之处明确说明。`;
const encode = `只按给出的求解答案转写结构。用 JSON 对象返回 markdown、molecules 和 route。每个 molecule 包含 name 和异构 smiles。route 含 start 和 steps，steps 的每项含 reaction、reagents、conditions 和 product。start、product 也使用 name 和 smiles。多个小问放在 answers 数组，各含 label 和上述字段。未确定的结构用 null。不得重新求解、增添或修改化学结论。`;
const jsonSchema = `只返回 JSON，例如 {"markdown":"必要的解答","molecules":[],"route":null}。需要图示时 molecules 的每项含 name 和异构 smiles；路线含 start 和 steps，每步写 reaction、reagents、conditions、product。多小问分别置于 answers，各含 label 和上述字段。`;
export const profiles = [
  'B', 'thinking', 'effort', 'budget', 'C', 'transport', 'format', 'prompt',
  'structure', 'D', 'E', 'context', 'F', 'G', 'split',
];

function requestFor(group, item, other) {
  const base = item.baselineRequest;
  const fromStandardized = ['E', 'context', 'F', 'G', 'split'].includes(group);
  if (fromStandardized) {
    if (typeof item.standardizedQuestion !== 'string' || !item.standardizedQuestion.trim()) return null;
    if (group === 'G' && !other) return null;
    if (group === 'context' && !item.standardizedHistory?.length) return null;
    return {
      ...(group === 'G' ? other.options : {
        thinking: { type: 'enabled' }, reasoning_effort: 'max',
        max_tokens: maxBudget, response_format: { type: 'text' },
      }),
      model: group === 'G' ? other.model : group === 'F' ? proModel : 'deepseek-flash',
      stream: base?.stream ?? false,
      messages: [
        { role: 'system', content: tutor },
        ...(group === 'context' ? item.standardizedHistory : []),
        { role: 'user', content: item.standardizedQuestion },
      ],
    };
  }
  if (!base) return null;
  if (group === 'B') return base;
  const setThinking = ['thinking', 'effort', 'C', 'transport', 'format', 'prompt', 'structure', 'D'].includes(group);
  const highBudget = !['thinking', 'effort'].includes(group);
  const replacePrompt = ['prompt', 'structure', 'D'].includes(group);
  return {
    ...base,
    ...(setThinking ? { thinking: { type: 'enabled' }, reasoning_effort: group === 'thinking' ? 'high' : 'max' } : {}),
    ...(highBudget ? { max_tokens: maxBudget } : {}),
    ...(group === 'transport' ? {
      stream: !base.stream, ...(!base.stream ? {} : { stream_options: undefined }),
    } : {}),
    ...(['format', 'structure', 'D'].includes(group) ? { response_format: { type: 'text' } } : {}),
    ...(replacePrompt ? { messages: [
      {
        role: 'system',
        content: group === 'prompt'
          ? `${tutor}\n${jsonSchema}`
          : group === 'structure' ? `${tutor}\n给出最终分子的异构 SMILES，并核对它与文字和题面立体信息一致。` : tutor,
      },
      ...base.messages.slice(1),
    ] } : {}),
  };
}

function checkRequest(request, id, group) {
  let outputTokensForEstimate = request.max_tokens;
  if (!Object.hasOwn(request, 'max_tokens') && request.model === 'deepseek-flash' &&
      ['B', 'thinking'].includes(group)) {
    // DeepSeek documents different defaults when max_tokens is omitted.
    if (request.thinking?.type === 'disabled') outputTokensForEstimate = 8_192;
    if (request.thinking?.type === 'enabled' && request.reasoning_effort === 'high') {
      outputTokensForEstimate = 65_536;
    }
  }
  if (typeof request.model !== 'string' || !request.model ||
      !Number.isSafeInteger(outputTokensForEstimate) || outputTokensForEstimate < 1 ||
      !Array.isArray(request.messages) || request.messages.length < 2 ||
      request.messages[0]?.role !== 'system' ||
      request.messages.some((message) => !['system', 'user', 'assistant'].includes(message?.role)) ||
      ['tools', 'tool_choice', 'web_search_options', 'safety_check'].some((option) => option in request)) {
    throw new Error(`Invalid or unsupported request profile for ${id}`);
  }
  return outputTokensForEstimate;
}

export function planComparison(cases, groups, repeats = 1, other) {
  if (!Number.isSafeInteger(repeats) || repeats < 1 || repeats > 20 ||
      !groups.length || groups.some((group) => !profiles.includes(group)) || new Set(groups).size !== groups.length) {
    throw new Error('Invalid groups or repeat count');
  }
  if (cases.length === 0 || cases.some(({ id }) => !/^[a-zA-Z0-9_-]+$/u.test(id)) ||
      new Set(cases.map(({ id }) => id)).size !== cases.length) throw new Error('Invalid case IDs');
  const tasks = [];
  const unavailable = [];
  for (const item of cases) {
    for (const group of groups) {
      const request = requestFor(group, item, other);
      if (!request) {
        unavailable.push({ id: item.id, group });
        continue;
      }
      const outputTokensForEstimate = checkRequest(request, item.id, group);
      const price = group === 'G' ? other.price : request.model === proModel ? proPrice : flashPrice;
      const inputEstimate = item.inputTokenEstimate ?? 16_000;
      if (!Number.isSafeInteger(inputEstimate) || inputEstimate < 1) throw new Error('Invalid input token estimate');
      const split = group === 'split';
      const estimatedUsd = (inputEstimate * price[0] + outputTokensForEstimate * price[1] +
        (split ? (inputEstimate + outputTokensForEstimate) * price[0] + 8_000 * price[1] : 0)) / 1e6;
      for (let repetition = 1; repetition <= repeats; repetition++) {
        tasks.push({ id: item.id, group, repetition, request, estimatedUsd, outputTokensForEstimate, price, calls: split ? 2 : 1 });
      }
    }
  }
  return {
    tasks, unavailable,
    requests: tasks.reduce((total, task) => total + task.calls, 0),
    estimatedUsd: tasks.reduce((total, task) => total + task.estimatedUsd, 0),
  };
}

const token = (value) => Number.isSafeInteger(value) && value >= 0 ? value : null;

export function readModelReply(body, streaming) {
  let content = '';
  let usage;
  let model;
  let finish;
  let done = !streaming;
  let malformed = 0;
  let hasReasoning = false;
  function read(payload) {
    if (payload?.usage) usage = payload.usage;
    if (typeof payload?.model === 'string' && /^[a-zA-Z0-9_.:/-]{1,128}$/u.test(payload.model)) model = payload.model;
    const choice = payload?.choices?.[0];
    const part = streaming ? choice?.delta : choice?.message;
    if (typeof part?.content === 'string') content += part.content;
    if (typeof part?.reasoning_content === 'string' && part.reasoning_content) hasReasoning = true;
    if (typeof choice?.finish_reason === 'string') {
      finish = ['stop', 'length', 'aborted', 'content_filter', 'insufficient_system_resource', 'tool_calls']
        .includes(choice.finish_reason) ? choice.finish_reason : 'unknown';
    }
  }
  if (streaming) {
    for (const event of body.split(/\r?\n\r?\n/u)) {
      const data = event.split(/\r?\n/u).filter((line) => line.startsWith('data:'))
        .map((line) => line.slice(5).trimStart()).join('\n');
      if (data === '[DONE]') { done = true; break; }
      if (data) {
        try { read(JSON.parse(data)); } catch { malformed++; }
      }
    }
  } else {
    try { read(JSON.parse(body)); } catch { malformed++; }
  }
  const completionTokens = token(usage?.completion_tokens);
  const reasoningTokens = token(usage?.completion_tokens_details?.reasoning_tokens);
  const safetyTokens = token(usage?.completion_tokens_details?.safety_tokens) ?? 0;
  const finalTokens = completionTokens != null && reasoningTokens != null && completionTokens >= reasoningTokens + safetyTokens
    ? completionTokens - reasoningTokens - safetyTokens : null;
  let jsonParsed;
  try {
    const decoded = JSON.parse(content);
    jsonParsed = decoded != null && !Array.isArray(decoded) && typeof decoded === 'object';
  } catch { jsonParsed = false; }
  return {
    content, model: model ?? null, finish: finish ?? null, done, malformed, hasReasoning, jsonParsed,
    promptTokens: token(usage?.prompt_tokens), completionTokens, reasoningTokens, finalTokens,
    totalTokens: token(usage?.total_tokens), cacheHitTokens: token(usage?.prompt_cache_hit_tokens),
  };
}

function redact(text, key) {
  return text.replaceAll(key, '[redacted]')
    .replace(/\b(?:file-api-|sk-)[\w-]+|data:image\/[^\s"`]+/gu, '[redacted]');
}

async function callModel(task, request, provider, saveAnswers) {
  const start = performance.now();
  const key = provider.key;
  try {
    const response = await fetch(provider.url, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(240_000),
      headers: { 'content-type': 'application/json', authorization: `Bearer ${key}` },
      body: JSON.stringify(request),
    });
    if (!response.ok) {
      await response.body?.cancel();
      return { status: response.status, milliseconds: Math.round(performance.now() - start) };
    }
    const { content, ...reply } = readModelReply(await response.text(),
      response.headers.get('content-type')?.includes('text/event-stream') ?? false);
    const finalAnswer = redact(content, key);
    const [inputRate, outputRate] = task.price;
    const estimatedUsd = reply.promptTokens != null && reply.completionTokens != null
      ? (reply.promptTokens * inputRate + reply.completionTokens * outputRate) / 1e6 : null;
    return {
      ...reply, status: response.status, estimatedUsd, milliseconds: Math.round(performance.now() - start),
      contentChars: content.trim().length,
      ...(saveAnswers ? { finalAnswer } : {}),
    };
  } catch (error) {
    return { failure: error.name === 'TimeoutError' ? 'timeout' : 'transport', milliseconds: Math.round(performance.now() - start) };
  }
}

function loadOther(env) {
  if (!env.HEXA_COMPARE_OTHER_URL || !env.HEXA_COMPARE_OTHER_MODEL) return undefined;
  let url;
  try { url = new URL(env.HEXA_COMPARE_OTHER_URL); } catch { throw new Error('Invalid other-provider URL'); }
  if (url.protocol !== 'https:' || url.username || url.password || url.search || url.hash || url.origin === new URL(endpoint).origin) {
    throw new Error('The other provider needs a separate HTTPS endpoint without credentials');
  }
  const rates = [env.HEXA_COMPARE_OTHER_INPUT_USD, env.HEXA_COMPARE_OTHER_OUTPUT_USD];
  if (rates.some((rate) => !rate || !Number.isFinite(Number(rate)) || Number(rate) < 0)) {
    throw new Error('Set both other-provider prices per million tokens');
  }
  return {
    url: url.href, key: env.HEXA_COMPARE_OTHER_KEY?.trim(), model: env.HEXA_COMPARE_OTHER_MODEL,
    price: rates.map(Number), options: JSON.parse(env.HEXA_COMPARE_OTHER_OPTIONS ?? '{}'),
  };
}

async function main() {
  const { values } = parseArgs({ options: {
    cases: { type: 'string' }, groups: { type: 'string', default: 'B,C,D,E,F,G' },
    ids: { type: 'string' },
    repeats: { type: 'string', default: '1' }, execute: { type: 'boolean' },
    'max-requests': { type: 'string' }, 'max-estimated-usd': { type: 'string' },
    'save-answers': { type: 'boolean' }, out: { type: 'string' },
  } });
  if (!values.cases) throw new Error('Pass --cases <manifest.json> or --cases - for stdin');
  const path = values.cases === '-' ? 0 : values.cases;
  const manifest = JSON.parse(readFileSync(path, 'utf8').replace(/^\uFEFF/u, ''));
  const selected = values.ids?.split(',');
  const cases = selected == null ? manifest.cases : manifest.cases.filter(({ id }) => selected.includes(id));
  if (selected && cases.length !== selected.length) throw new Error('Unknown or duplicated ID');
  const other = loadOther(process.env);
  const plan = planComparison(cases, values.groups.split(','), Number(values.repeats), other);
  const summary = {
    groups: values.groups.split(','), repeats: Number(values.repeats),
    requests: plan.requests, estimatedUsd: plan.estimatedUsd, unavailable: plan.unavailable,
    profiles: plan.tasks.map(({ id, group, repetition, request, calls, outputTokensForEstimate }) => ({
      id, group, repetition, calls, model: request.model, thinking: request.thinking?.type,
      effort: request.reasoning_effort, maxTokens: request.max_tokens,
      ...(request.max_tokens === undefined ? { estimatedDefaultMaxTokens: outputTokensForEstimate } : {}),
      responseFormat: request.response_format?.type, stream: request.stream,
      expectsJson: request.response_format?.type === 'json_object' || /\bJSON\b/iu.test(request.messages[0].content),
    })),
  };
  console.log(JSON.stringify(summary, null, 2));
  if (!values.execute) return;
  const maxRequests = Number(values['max-requests']);
  const maxEstimate = Number(values['max-estimated-usd']);
  if (!values.out || !Number.isSafeInteger(maxRequests) || !Number.isFinite(maxEstimate) ||
      plan.requests > maxRequests || plan.estimatedUsd > maxEstimate) {
    throw new Error('Execution needs an output path and explicit request and estimated cost limits');
  }
  if (!plan.requests) throw new Error('No runnable profiles');
  const official = { url: endpoint, key: process.env.DEEPSEEK_API_KEY?.trim() };
  if (plan.tasks.some(({ group }) => !(group === 'G' ? other?.key : official.key))) {
    throw new Error('Missing API credential for a selected provider');
  }
  const report = { source: 'liveDirect', ...summary, results: [] };
  writeFileSync(values.out, JSON.stringify(report, null, 2), { flag: 'wx' });
  for (const [index, task] of plan.tasks.entries()) {
    const { request, group, id, repetition } = task;
    const first = await callModel(task, request, group === 'G' ? other : official, values['save-answers'] || group === 'split');
    const calls = [first];
    if (group === 'split') {
      const { finalAnswer } = first;
      if (first.finish === 'stop' && first.malformed === 0 && finalAnswer?.trim()) {
        calls.push(await callModel(task, {
          ...request, stream: false, max_tokens: 8_000, reasoning_effort: 'low', response_format: { type: 'json_object' },
          messages: [
            { role: 'system', content: encode }, request.messages.at(-1),
            { role: 'user', content: finalAnswer },
          ],
        }, official, values['save-answers']));
      }
      if (!values['save-answers']) delete first.finalAnswer;
    }
    report.results.push({ id, group, repetition, config: summary.profiles[index], calls });
    writeFileSync(values.out, JSON.stringify(report, null, 2));
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((error) => {
    console.error(error instanceof SyntaxError ? 'Invalid JSON configuration' : error.message);
    process.exitCode = 1;
  });
}
