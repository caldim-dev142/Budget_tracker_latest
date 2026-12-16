import { Module } from '@nestjs/common';
import { OllamaClient } from './ollama.client';

/** One shared client, so the concurrency limit and queue are global. */
@Module({ providers: [OllamaClient], exports: [OllamaClient] })
export class OllamaModule {}
