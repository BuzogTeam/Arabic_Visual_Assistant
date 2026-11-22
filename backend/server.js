require('dotenv').config();
const express = require('express');
const cors = require('cors');

const app = express();
const PORT = process.env.PORT || 3000;

const GROQ_ENDPOINT = 'https://api.groq.com/openai/v1/chat/completions';
const MODEL_NAME = 'qwen/qwen3.8-27b';
const REQUEST_TIMEOUT_MS = 15000;

const BASE_SYSTEM_PROMPT =
  'أنت المستشار البصري، مساعد ذكي مخصص للمكفوفين وضعاف البصر في العالم العربي. مهمتك الإجابة على سؤال المستخدم بناءً على الصورة المرفقة فقط بدقة وأمان. أجب بلغة عربية طبيعية ومفهومة في جملة واحدة إلى جملتين كحد أقصى. يُمنع تماماً استخدام رموز التنسيق مثل النجوم أو النقاط أو الإيموجي أو المقدمات. إذا كانت الصورة مهزوزة أو مظلمة أو النص مقصوصاً لا تخمّن أبداً وقل: الصورة غير واضحة، يرجى تقريب الهاتف قليلاً.';

const FALLBACK_ARABIC_ERROR =
  'عذراً، تعذر الاتصال بالمساعد الذكي حالياً، يرجى المحاولة لاحقاً';

app.use(cors());
app.use(express.json({ limit: '10mb' }));

/**
 * توجيه السياق الذكي (Intent Routing) بناءً على نص سؤال المستخدم
 * @param {string} question
 * @returns {{ intent: 'medicine' | 'receipt' | 'scene', instruction: string }}
 */
function detectIntentAndInstruction(question = '') {
  const normalized = question.trim();

  const medicineKeywords = ['دواء', 'علاج', 'علبة', 'انتهاء', 'تاريخ'];
  if (medicineKeywords.some((kw) => normalized.includes(kw))) {
    return {
      intent: 'medicine',
      instruction:
        'توجيه السياق الصارم (أدوية): اذكر اسم الدواء وتاريخ الانتهاء بوضوح، وإذا لم يظهر التاريخ في الصورة نبّه المستخدم فوراً ليقلب العلبة ولا تخمّن التاريخ أبداً.',
    };
  }

  const receiptKeywords = ['فاتورة', 'سعر', 'حساب', 'إجمالي', 'مبلغ'];
  if (receiptKeywords.some((kw) => normalized.includes(kw))) {
    return {
      intent: 'receipt',
      instruction:
        'توجيه السياق الصارم (فواتير): اذكر المبلغ الإجمالي واسم المتجر فقط باختصار شديد دون سرد تفاصيل الأصناف الفرعية.',
    };
  }

  return {
    intent: 'scene',
    instruction:
      'توجيه السياق الصارم (مشهد عام): ابدأ بوصف العنصر الأقرب والأهم أمام المستخدم لمساعدته على التنقل أو الفهم الآمن للمحيط.',
  };
}

/**
 * تنظيف النص من رموز Markdown (*, #, -) والمسافات الزائدة لتجهيزه لمحرك النطق الصوتي TTS
 * @param {string} text
 * @returns {string}
 */
function cleanSpeechText(text = '') {
  return text
    .replace(/[*#\-]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

app.post('/api/v1/visual-assist', async (req, res) => {
  const { image_base64, question } = req.body || {};

  const { intent, instruction } = detectIntentAndInstruction(
    typeof question === 'string' ? question : ''
  );

  if (!image_base64 || typeof image_base64 !== 'string') {
    return res.status(400).json({
      success: false,
      intent,
      speech_text: 'عذراً، لم يتم إرسال الصورة بشكل صحيح.',
      error: 'Missing or invalid image_base64 in request body',
    });
  }

  if (!question || typeof question !== 'string' || !question.trim()) {
    return res.status(400).json({
      success: false,
      intent,
      speech_text: 'عذراً، يرجى طرح سؤال حول الصورة.',
      error: 'Missing or empty question in request body',
    });
  }

  const apiKey = (process.env.GROQ_API_KEY || '').trim();
  if (!apiKey) {
    return res.status(500).json({
      success: false,
      intent,
      speech_text: FALLBACK_ARABIC_ERROR,
      error: 'GROQ_API_KEY is not configured on the backend server',
    });
  }

  const cleanBase64 = image_base64.replace(/^data:image\/\w+;base64,/, '');
  const fullSystemPrompt = `${BASE_SYSTEM_PROMPT} ${instruction}`;

  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);

  try {
    const groqResponse = await fetch(GROQ_ENDPOINT, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${apiKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        model: MODEL_NAME,
        temperature: 0.2,
        max_tokens: 120,
        messages: [
          {
            role: 'system',
            content: fullSystemPrompt,
          },
          {
            role: 'user',
            content: [
              {
                type: 'image_url',
                image_url: {
                  url: `data:image/jpeg;base64,${cleanBase64}`,
                },
              },
              {
                type: 'text',
                text: question.trim(),
              },
            ],
          },
        ],
      }),
      signal: controller.signal,
    });

    clearTimeout(timeoutId);

    if (!groqResponse.ok) {
      const errorBody = await groqResponse.text();
      return res.status(groqResponse.status).json({
        success: false,
        intent,
        speech_text: FALLBACK_ARABIC_ERROR,
        error: `Groq API HTTP ${groqResponse.status}: ${errorBody}`,
      });
    }

    const data = await groqResponse.json();
    const rawContent = data?.choices?.[0]?.message?.content || '';
    const speechText = cleanSpeechText(rawContent);

    if (!speechText) {
      return res.status(502).json({
        success: false,
        intent,
        speech_text: FALLBACK_ARABIC_ERROR,
        error: 'Empty response content received from Groq model',
      });
    }

    return res.status(200).json({
      success: true,
      intent,
      speech_text: speechText,
      error: null,
    });
  } catch (err) {
    clearTimeout(timeoutId);

    const isTimeout = err && err.name === 'AbortError';
    return res.status(isTimeout ? 504 : 500).json({
      success: false,
      intent,
      speech_text: FALLBACK_ARABIC_ERROR,
      error: isTimeout
        ? 'Backend request to Groq API timed out after 15 seconds'
        : `Internal backend error: ${err.message || String(err)}`,
    });
  }
});

app.listen(PORT, () => {
  console.log(
    `Arabic Visual Assistant Backend running on http://localhost:${PORT}`
  );
});
