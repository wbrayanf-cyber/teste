export default { async fetch(request, env) {
 if (request.method !== 'POST') return Response.json({error:'POST required'}, {status:405});
 try {
 const ip = request.headers.get('CF-Connecting-IP');
 if (!ip) return Response.json({error:'Forbidden'}, {status:403});
 const {success} = await env.CHAT_LIMIT.limit({key:ip});
 if (!success) return Response.json({error:'Limite de mensagens. Aguarde um minuto.'}, {status:429});
 const reader = request.body?.getReader();
 if (!reader) return Response.json({error:'Invalid body'}, {status:400});
 const decoder = new TextDecoder(); let raw = '', size = 0;
 while (true) { const {done,value} = await reader.read(); if (done) break; size += value.byteLength; if (size > 24000) { await reader.cancel(); return Response.json({error:'Too large'}, {status:413}); } raw += decoder.decode(value,{stream:true}); }
 raw += decoder.decode();
 let parsed; try { parsed = JSON.parse(raw); } catch { return Response.json({error:'Invalid JSON'}, {status:400}); }
 const messages = parsed?.messages;
 if (!Array.isArray(messages) || !messages.length || messages.length > 20 || !messages.every(m => m && ['user','assistant'].includes(m.role) && typeof m.content === 'string' && m.content.length <= 8000)) return Response.json({error:'Invalid messages'}, {status:400});
 const result = await env.AI.run('@cf/meta/llama-3.3-70b-instruct-fp8-fast', {messages:[{role:'system',content:'Você é um assistente útil. Responda no idioma do usuário.'}, ...messages],max_tokens:512});
 if (typeof result.response !== 'string') throw Error('Invalid model response');
 return Response.json({response:result.response});
 } catch (err) { console.error(err); return Response.json({error:'Falha na IA'}, {status:502}); }
}};
