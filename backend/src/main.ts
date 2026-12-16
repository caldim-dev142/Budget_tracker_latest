import 'dotenv/config';
import './common/bigint-json';
import * as Sentry from '@sentry/nestjs';
import { scrubSentryEvent } from './common/sentry/sentry.scrubber';
import { generateRequestId } from './common/utils/request-id.util';
import { NestFactory } from '@nestjs/core';
import {
  FastifyAdapter,
  NestFastifyApplication,
} from '@nestjs/platform-fastify';
import { ValidationPipe } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { SwaggerModule, DocumentBuilder } from '@nestjs/swagger';
import { existsSync, readFileSync } from 'fs';
import { join } from 'path';
import { parse as parseQueryString } from 'querystring';
import { AppModule } from './app.module';
import { HttpExceptionFilter } from './common/filters/http-exception.filter';
import { resolveBodyLimitBytes } from './common/body-limit';

// Sentry initialization — must happen as early as possible before Nest app creation.
// If SENTRY_DSN is unset (local dev, CI), Sentry cleanly no-ops without error.
if (process.env.SENTRY_DSN) {
  try {
    Sentry.init({
      dsn: process.env.SENTRY_DSN,
      environment: process.env.SENTRY_ENVIRONMENT || process.env.NODE_ENV || 'development',
      sendDefaultPii: false,
      beforeSend: scrubSentryEvent,
    });
  } catch (err) {
    // Fail-safe: Sentry initialization error must never crash or block server startup.
    console.error('[Sentry] Initialization failed:', err);
  }
}

async function bootstrap() {
  const logLevel =
    process.env.LOG_LEVEL ||
    (process.env.NODE_ENV === 'development' ? 'debug' : 'info');

  const app = await NestFactory.create<NestFastifyApplication>(
    AppModule,
    new FastifyAdapter({
      logger: {
        level: logLevel,
        redact: {
          paths: [
            'req.headers.authorization',
            'req.headers.cookie',
            'req.body',
            'res.headers["set-cookie"]',
          ],
          remove: true,
        },
        serializers: {
          req(req: any) {
            return {
              id: req.id,
              method: req.method,
              url: req.url,
            };
          },
        },
      },
      disableRequestLogging: true,
      requestIdHeader: 'x-request-id',
      genReqId: generateRequestId,
      // SECURITY: behind a reverse proxy (Nginx, a tunnel, a load balancer)
      // every request arrives from the proxy's IP, so rate limiting would
      // become a single global bucket instead of per-client. trustProxy makes
      // Fastify read the real client IP from X-Forwarded-For.
      //
      // Only enable it when actually behind a proxy you control — trusting the
      // header on a directly-exposed server lets anyone spoof their IP and
      // sidestep the throttler entirely.
      trustProxy: process.env.TRUST_PROXY === 'true',
      // PERFORMANCE/AVAILABILITY: the app pushes the household's full state on
      // sync, so a long-lived household easily exceeds Fastify's 1 MiB default
      // and every sync then fails with 413 forever. Configurable, default 10 MiB.
      bodyLimit: resolveBodyLimitBytes(process.env.BODY_LIMIT_MB),
    }),
    // Body parsers are registered explicitly below (Nest's automatic JSON parser would collide
    // with the empty-body-tolerant parser and abort bootstrap with FST_ERR_CTP_ALREADY_PRESENT).
    { bodyParser: false },
  );

  // Enable shutdown hooks so Nest catches termination signals (SIGTERM, SIGINT),
  // closes Fastify HTTP listener to drain in-flight requests, and calls OnModuleDestroy.
  app.enableShutdownHooks();

  // Global exception filter for structured JSON error responses
  app.useGlobalFilters(new HttpExceptionFilter());

  // Global validation pipe (doc 06 §2.3 DTOs)
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,       // Strip unknown fields
      forbidNonWhitelisted: true,
      transform: true,        // Auto-transform types
      transformOptions: { enableImplicitConversion: true },
    }),
  );

  // Security headers, health check, and Content-Type handling
  const fastifyInstance = app.getHttpAdapter().getInstance();

  // JSON body parser that accepts an empty body. Endpoints such as DELETE /users/me,
  // DELETE /households/me, DELETE /households/members/:id and POST /months/reopen take no body,
  // but clients (and the onRequest hook below) send `Content-Type: application/json`.
  // Fastify's default parser rejects that combination with a 500. Non-empty bodies keep using
  // Fastify's default (prototype-poisoning-safe) JSON parser, so malformed JSON is still a 400.
  const defaultJsonParser = fastifyInstance.getDefaultJsonParser('error', 'error');
  const { bodyLimit } = fastifyInstance.initialConfig;
  fastifyInstance.removeContentTypeParser('application/json');
  fastifyInstance.addContentTypeParser(
    'application/json',
    { parseAs: 'string', bodyLimit },
    (request: any, body: string, done: (err: Error | null, body?: unknown) => void) => {
      if (typeof body !== 'string' || body.trim().length === 0) {
        done(null, {});
        return;
      }
      defaultJsonParser(request, body, done);
    },
  );

  // Same urlencoded handling Nest registers by default (kept for parity now that bodyParser is false).
  fastifyInstance.addContentTypeParser(
    'application/x-www-form-urlencoded',
    { parseAs: 'string', bodyLimit },
    (_request: any, body: string, done: (err: Error | null, body?: unknown) => void) => {
      done(null, parseQueryString(body));
    },
  );

  fastifyInstance.get('/health', async () => {
    return {
      status: 'ok',
      service: 'budget-tracker-backend',
      timestamp: new Date().toISOString(),
    };
  });

  // Public compliance HTML pages (Google Play Store requirements — no auth/JWT).
  const loadPublicHtml = (filename: string): string => {
    const cwdPath = join(process.cwd(), 'public', filename);
    const relPath = join(__dirname, '..', 'public', filename);
    const filePath = existsSync(cwdPath) ? cwdPath : relPath;
    return readFileSync(filePath, 'utf-8');
  };

  const publicHtmlPages: Array<{ paths: string[]; html: string }> = [
    { paths: ['/privacy', '/privacy/'], html: loadPublicHtml('privacy.html') },
    { paths: ['/account-deletion', '/account-deletion/'], html: loadPublicHtml('account-deletion.html') },
  ];

  for (const page of publicHtmlPages) {
    for (const routePath of page.paths) {
      fastifyInstance.get(routePath, async (_request: any, reply: any) => {
        reply
          .status(200)
          .header('Content-Type', 'text/html; charset=utf-8')
          // Allow the page's embedded <style> block while keeping scripts/frames blocked.
          .header('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'");
        return page.html;
      });
    }
  }

  fastifyInstance.addHook('onRequest', (request: any, reply: any, done: () => void) => {
    request.rawStartTime = Date.now();
    if (request.id) {
      reply.header('x-request-id', request.id);
    }
    reply.header('X-Content-Type-Options', 'nosniff');
    reply.header('X-Frame-Options', 'SAMEORIGIN');
    reply.header('X-XSS-Protection', '1; mode=block');
    reply.header('Referrer-Policy', 'strict-origin-when-cross-origin');

    // This is a JSON API: nothing should ever be rendered, framed or embedded.
    reply.header('Content-Security-Policy', "default-src 'none'; frame-ancestors 'none'");
    reply.header('Cross-Origin-Resource-Policy', 'same-origin');
    reply.header('Permissions-Policy', 'geolocation=(), microphone=(), camera=()');
    // Don't advertise the framework/version to attackers.
    reply.removeHeader('X-Powered-By');

    // HSTS only over TLS — sending it on plaintext dev traffic would pin
    // localhost to https:// in the browser and break local development.
    if (request.protocol === 'https') {
      reply.header('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
    }

    // Default missing content-type on requests so Fastify doesn't reject with 415 Unsupported Media Type: undefined
    if (!request.headers['content-type']) {
      request.headers['content-type'] = 'application/json';
    }
    done();
  });

  fastifyInstance.addHook('onResponse', (request: any, reply: any, done: () => void) => {
    const duration = Date.now() - (request.rawStartTime || Date.now());
    if (request.url !== '/health') {
      request.log.info(
        {
          reqId: request.id,
          method: request.method,
          url: request.url,
          statusCode: reply.statusCode,
          durationMs: duration,
        },
        `[HTTP] ${request.method} ${request.url} ${reply.statusCode} - ${duration}ms`,
      );
    }
    done();
  });

  // CORS — permissive in development (LAN mobile/web clients), restricted in production.
  //
  // SECURITY: this used to be gated on NODE_ENV alone, together with Swagger
  // exposure and verbose error messages. A deployment that forgot to set
  // NODE_ENV=production therefore got wildcard-CORS-with-credentials, public
  // API docs and leaked internal error text all at once. Each concern now has
  // its own explicit switch, so one missed variable cannot open all three.
  const corsOrigins = process.env.CORS_ORIGINS;
  const isProduction = process.env.NODE_ENV === 'production';

  // Opt-IN, and only outside production: wildcard CORS never activates by
  // omission. Set CORS_ALLOW_ALL=true for LAN development.
  const allowAllCors = !isProduction && process.env.CORS_ALLOW_ALL === 'true';

  const allowedOrigins = corsOrigins
    ? corsOrigins.split(',').map((o) => o.trim()).filter((o) => o.length > 0)
    : [];

  if (allowAllCors) {
    console.warn(
      '[SECURITY] CORS_ALLOW_ALL=true — every origin is permitted with credentials. ' +
        'Development only; never set this in production.',
    );
  }

  app.enableCors({
    origin: allowAllCors ? true : allowedOrigins.length > 0 ? allowedOrigins : false,
    credentials: true,
  });

  // Swagger API docs — own switch, defaults to OFF in production.
  const enableSwagger = process.env.ENABLE_SWAGGER
    ? process.env.ENABLE_SWAGGER === 'true'
    : !isProduction;

  if (enableSwagger) {
    const config = new DocumentBuilder()
      .setTitle('Budget Tracker API')
      .setDescription('Personal/family budget tracker — INR, six-layer waterfall')
      .setVersion('1.0')
      .addBearerAuth()
      .build();
    const document = SwaggerModule.createDocument(app, config);
    SwaggerModule.setup('api/docs', app, document);
  }

  const configService = app.get(ConfigService);
  const port = configService.get<number>('PORT') ?? parseInt(process.env.PORT ?? '3001', 10);
  await app.listen(port, '0.0.0.0');
  console.log(`Budget Tracker API running on http://0.0.0.0:${port}`);
  if (enableSwagger) {
    console.log(`Swagger docs: http://localhost:${port}/api/docs`);
  }
}

bootstrap().catch((err) => {
  console.error('Fatal bootstrap error:', err);
  process.exit(1);
});
